defmodule SelectoMix.DomainCheckCLITest do
  use ExUnit.Case, async: false
  @host Path.expand("../integration/domain_check_host", __DIR__)

  setup_all do
    host = Path.join(System.tmp_dir!(), "selecto-cli-host-#{System.unique_integer([:positive])}")
    File.mkdir_p!(host)
    for file <- ~w(mix.exs mix.lock), do: File.cp!(Path.join(@host, file), Path.join(host, file))
    # Copy prepared locked dependency sources too; all build output and the
    # synthetic source stay inside this disposable host, including aborted runs.
    File.cp_r!(Path.join(@host, "deps"), Path.join(host, "deps"))
    project = Path.join(host, "mix.exs")

    source =
      File.read!(project)
      |> String.replace("\"../../../selecto\"", inspect(Path.expand("../../../selecto", @host)))
      |> String.replace("path: \"../..\"", "path: " <> inspect(Path.expand("../..", @host)))

    File.write!(project, source)
    on_exit(fn -> File.rm_rf!(host) end)
    Process.put(:domain_check_host, host)

    {output, status} =
      System.cmd("mix", ["compile"], cd: host, env: child_env(), stderr_to_stdout: true)

    assert status == 0, output
    %{host: host}
  end

  setup %{host: host} do
    Process.put(:domain_check_host, host)

    dir =
      Path.join(System.tmp_dir!(), "selecto-authored-cli-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "real host CLI retains library shape, strict status and ordered input results", %{dir: dir} do
    domain = %{
      "schema_version" => 2,
      "name" => "Items",
      "source" => %{
        "source_table" => "items",
        "primary_key" => "id",
        "columns" => %{"id" => %{"type" => "integer"}}
      },
      "schemas" => %{}
    }

    file = Path.join(dir, "items.json")
    File.write!(file, Jason.encode!(domain))
    {output, 0} = cli([file])
    result = Jason.decode!(output)
    assert result["valid"]
    assert [%{"code" => "missing_field_description"}] = result["warnings"]
    {strict, 1} = cli(["--strict", file])
    assert Jason.decode!(strict) == result
    invalid = Path.join(dir, "invalid.json")
    File.write!(invalid, "{")
    {output, 1} = cli([invalid, file])
    assert [%{"valid" => false}, ^result] = Jason.decode!(output)
  end

  test "unreadable precedence, malformed adapter and usage use process status 2", %{dir: dir} do
    invalid = Path.join(dir, "invalid.json")
    missing = Path.join(dir, "missing.json")
    File.write!(invalid, "{")
    {output, 2} = cli([invalid, missing])

    assert [%{"valid" => false}, %{"file" => ^missing, "unreadable" => true}] =
             Jason.decode!(output)

    {"", 2} = cli(["--adapter-config", invalid, missing])
    {"", 2} = cli(["--format", "wrong", invalid])
    File.write!(invalid, <<255>>)
    {output, 2} = cli([invalid])
    assert %{"file" => ^invalid, "unreadable" => true} = Jason.decode!(output)
  end

  test "text rendering escapes terminal controls and Unicode formatting" do
    assert SelectoMix.DomainCheckCLI.safe_text("a\n\u202Eb\u2028") == "a\\u{A}\\u{202E}b\\u{2028}"
  end

  test "recompilation and concurrent build-lock output leave JSON stdout clean", %{dir: dir} do
    file = Path.join(dir, "invalid.json")
    File.write!(file, "{")
    source = Path.join(Process.get(:domain_check_host), "lib/synthetic_recompile.ex")
    File.mkdir_p!(Path.dirname(source))
    File.write!(source, "defmodule SyntheticDomainCheckRecompile do\n  def value, do: :ok\nend\n")
    on_exit(fn -> File.rm(source) end)
    # A real host change forces compilation inside the task. No observer lock
    # or precompile is allowed to keep these process outputs parseable.
    outputs =
      1..3
      |> Enum.map(fn _ ->
        host = Process.get(:domain_check_host)

        Task.async(fn ->
          Process.put(:domain_check_host, host)
          cli([file])
        end)
      end)
      |> Enum.map(&Task.await(&1, 60_000))

    for {output, status} <- outputs do
      assert status == 1
      assert %{"valid" => false} = Jason.decode!(output)
    end
  end

  test "multiple files include a formerly crashing declaration and keep the full ordered result array",
       %{dir: dir} do
    doc = %{
      "schema_version" => 2,
      "name" => "Items",
      "source" => %{
        "source_table" => "items",
        "primary_key" => "id",
        "columns" => %{"id" => %{"type" => "integer"}}
      },
      "schemas" => %{},
      "writes" => %{
        "operations" => %{"update" => %{"enabled" => true}},
        "fields" => %{"id" => %{"updatable" => true}}
      },
      "editors" => %{"e" => %{"fields" => ["id", "id"]}}
    }

    paths =
      for {name, input} <- [{"first", "{"}, {"crashing", Jason.encode!(doc)}, {"last", "{}"}] do
        file = Path.join(dir, name <> ".json")
        File.write!(file, input)
        file
      end

    {output, 1} = cli(paths)
    assert [first, middle, last] = Jason.decode!(output)
    assert first["valid"] == false
    assert last["valid"] == false
    assert [%{"code" => "invalid_domain", "pointer" => "/editors/e/fields/1"}] = middle["errors"]
  end

  defp cli(args),
    do:
      System.cmd("mix", ["selecto.domain.check", "--format", "json" | args],
        cd: Process.get(:domain_check_host),
        env: child_env()
      )

  defp child_env,
    do: [
      {"MIX_ENV", "dev"},
      {"MIX_BUILD_PATH", nil},
      {"MIX_DEPS_PATH", nil},
      {"MIX_LOCKFILE", nil}
    ]
end
