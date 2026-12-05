defmodule SelectoMix.DomainCheckCLITest do
  use ExUnit.Case, async: false
  @host Path.expand("../integration/domain_check_host", __DIR__)

  setup_all do
    {output, status} =
      System.cmd("mix", ["compile"], cd: @host, env: child_env(), stderr_to_stdout: true)

    assert status == 0, output
    :ok
  end

  setup do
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
    source = Path.join(@host, "lib/synthetic_recompile.ex")
    File.mkdir_p!(Path.dirname(source))
    File.write!(source, "defmodule SyntheticDomainCheckRecompile do\n  def value, do: :ok\nend\n")
    on_exit(fn -> File.rm(source) end)
    # A real host change forces compilation inside the task. No observer lock
    # or precompile is allowed to keep these process outputs parseable.
    outputs =
      1..3
      |> Enum.map(fn _ -> Task.async(fn -> cli([file]) end) end)
      |> Enum.map(&Task.await(&1, 60_000))

    for {output, status} <- outputs do
      assert status == 1
      assert %{"valid" => false} = Jason.decode!(output)
    end
  end

  defp cli(args),
    do:
      System.cmd("mix", ["selecto.domain.check", "--format", "json" | args],
        cd: @host,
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
