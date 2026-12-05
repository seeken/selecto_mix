defmodule SelectoMix.DomainCheckCLI do
  @moduledoc false
  @max_bytes 16_777_216
  @switches [format: :string, strict: :boolean, adapter_config: :string]

  def run(args) do
    {opts, files, invalid} = OptionParser.parse(args, strict: @switches)
    format = Keyword.get(opts, :format, "text")
    if invalid != [] or files == [] or format not in ["text", "json"], do: usage()
    adapter = adapter_options(opts)

    {results, status} =
      Enum.map_reduce(files, 0, fn file, status ->
        case read(file) do
          {:ok, text} ->
            result = apply(Selecto.Domain, :check, [text, adapter])
            refused = not result["valid"] or (opts[:strict] == true and result["warnings"] != [])
            {result, max(status, if(refused, do: 1, else: 0))}

          :unreadable ->
            IO.puts(:stderr, "Unreadable input: " <> safe_text(file))
            {%{"file" => file, "unreadable" => true}, 2}
        end
      end)

    result = if length(results) == 1, do: hd(results), else: results
    if format == "json", do: IO.puts(Jason.encode!(result)), else: print_text(files, results)
    if status != 0, do: exit({:shutdown, status})
    :ok
  end

  defp adapter_options(opts) do
    case Keyword.fetch(opts, :adapter_config) do
      :error ->
        []

      {:ok, file} ->
        case read(file) do
          :unreadable ->
            usage("Unreadable adapter configuration: " <> safe_text(file))

          {:ok, text} ->
            errors = apply(Selecto.Domain.Check, :adapter_errors, [text])

            if errors != [] do
              errors
              |> then(&apply(Selecto.Domain.Check, :findings, [&1, "error"]))
              |> Enum.each(fn error ->
                IO.puts(:stderr, error["code"] <> ": " <> error["message"])
              end)

              exit({:shutdown, 2})
            end

            [adapter_config: text]
        end
    end
  end

  # A file at the byte limit is checked normally. Reading one extra byte lets
  # core report an oversize validation finding without allocating the file.
  defp read(path) do
    with {:ok, %{type: :regular}} <- File.stat(path),
         {:ok, bytes} when is_binary(bytes) <-
           File.open(path, [:read, :binary], &IO.binread(&1, @max_bytes + 1)),
         true <- byte_size(bytes) > @max_bytes or String.valid?(bytes) do
      {:ok, bytes}
    else
      # An empty regular file is readable malformed JSON (exit 1).
      {:ok, :eof} -> {:ok, ""}
      _ -> :unreadable
    end
  end

  defp print_text(files, results) do
    Enum.zip(files, results)
    |> Enum.each(fn {file, result} ->
      IO.puts(safe_text(file))

      if result["unreadable"] do
        IO.puts("ERROR unreadable")
      else
        Enum.each(
          [{"ERROR", "errors"}, {"ERROR", "adapter_errors"}, {"WARNING", "warnings"}],
          fn {label, key} ->
            Enum.each(Map.get(result, key, []), fn finding ->
              IO.puts(
                "#{label} #{safe_text(finding["pointer"])} #{finding["code"]}: #{finding["message"]} #{finding["suggestion"]}"
              )
            end)
          end
        )

        if result["valid"], do: IO.puts("Valid domain")
      end
    end)
  end

  def safe_text(text) do
    Regex.replace(~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u, text, fn value ->
      value
      |> String.to_charlist()
      |> Enum.map_join(fn code -> "\\u{" <> Integer.to_string(code, 16) <> "}" end)
    end)
  end

  defp usage(
         message \\ "Usage: mix selecto.domain.check [--format text|json] [--strict] [--adapter-config FILE] FILE..."
       ) do
    IO.puts(:stderr, message)
    exit({:shutdown, 2})
  end
end
