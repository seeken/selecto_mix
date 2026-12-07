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

    {output, status} =
      System.cmd("mix", ["compile"], cd: host, env: child_env(), stderr_to_stdout: true)

    assert status == 0, output
    %{host: host}
  end

  setup do
    dir =
      Path.join(System.tmp_dir!(), "selecto-authored-cli-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "real host CLI retains library shape, strict status and ordered input results", %{
    dir: dir,
    host: host
  } do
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
    {output, 0} = cli(host, [file])
    result = Jason.decode!(output)
    assert result["valid"]
    assert [%{"code" => "missing_field_description"}] = result["warnings"]
    {strict, 1} = cli(host, ["--strict", file])
    assert Jason.decode!(strict) == result
    invalid = Path.join(dir, "invalid.json")
    File.write!(invalid, "{")
    {output, 1} = cli(host, [invalid, file])
    assert [%{"valid" => false}, ^result] = Jason.decode!(output)
  end

  test "JSON output is UTF-8 whatever the locale", %{dir: dir, host: host} do
    domain = %{
      "schema_version" => 2,
      "name" => "Café 東京",
      "source" => %{
        "source_table" => "items",
        "primary_key" => "id",
        "columns" => %{"id" => %{"type" => "integer"}}
      },
      "schemas" => %{}
    }

    file = Path.join(dir, "items.json")
    File.write!(file, Jason.encode!(domain))

    for locale <- ["C", "en_US.UTF-8"] do
      {output, 0} =
        System.cmd("mix", ["selecto.domain.check", "--format", "json", file],
          cd: host,
          env: [{"LC_ALL", locale} | child_env()]
        )

      assert Jason.decode!(output)["domain"] == "Café 東京"
    end
  end

  test "unreadable precedence, malformed adapter and usage use process status 2", %{
    dir: dir,
    host: host
  } do
    invalid = Path.join(dir, "invalid.json")
    missing = Path.join(dir, "missing.json")
    File.write!(invalid, "{")
    {output, 2} = cli(host, [invalid, missing])

    assert [%{"valid" => false}, %{"file" => ^missing, "unreadable" => true}] =
             Jason.decode!(output)

    {"", 2} = cli(host, ["--adapter-config", invalid, missing])
    {"", 2} = cli(host, ["--format", "wrong", invalid])
    File.write!(invalid, <<255>>)
    {output, 2} = cli(host, [invalid])
    assert %{"file" => ^invalid, "unreadable" => true} = Jason.decode!(output)
  end

  test "text rendering escapes terminal controls and Unicode formatting" do
    assert SelectoMix.DomainCheckCLI.safe_text("a\n\u202Eb\u2028") == "a\\u{A}\\u{202E}b\\u{2028}"
  end

  test "recompilation and concurrent build-lock output leave JSON stdout clean", %{
    dir: dir,
    host: host
  } do
    file = Path.join(dir, "invalid.json")
    File.write!(file, "{")
    source = Path.join(host, "lib/synthetic_recompile.ex")
    File.mkdir_p!(Path.dirname(source))
    File.write!(source, "defmodule SyntheticDomainCheckRecompile do\n  def value, do: :ok\nend\n")
    on_exit(fn -> File.rm(source) end)
    # A real host change forces compilation inside the task. No observer lock
    # or precompile is allowed to keep these process outputs parseable.
    outputs =
      1..3
      |> Enum.map(fn _ ->
        Task.async(fn ->
          cli(host, [file])
        end)
      end)
      |> Enum.map(&Task.await(&1, 60_000))

    for {output, status} <- outputs do
      assert status == 1
      assert %{"valid" => false} = Jason.decode!(output)
    end
  end

  test "multiple files include a formerly crashing declaration and keep the full ordered result array",
       %{dir: dir, host: host} do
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

    {output, 1} = cli(host, paths)
    assert [first, middle, last] = Jason.decode!(output)
    assert first["valid"] == false
    assert last["valid"] == false
    assert [%{"code" => "invalid_domain", "pointer" => "/editors/e/fields/1"}] = middle["errors"]
  end

  test "all container crash documents survive one ordered multi-file CLI run", %{host: host} do
    files = Path.wildcard(Path.join(__DIR__, "fixtures/domain_check/crash2/*.json"))
    assert length(files) == 13
    {output, 1} = cli(host, files)
    results = Jason.decode!(output)
    assert length(results) == length(files)

    for {file, result} <- Enum.zip(files, results) do
      expected =
        case Path.basename(file) do
          "association_aggregate_ex_17.json" -> "/source/columns/total/computed"
          "domain_contract_actions_ex_200.json" -> "/actions/approve"
          "domain_contract_computed_values_ex_378.json" -> "/source/columns/backup_id"
          "domain_contract_imports_ex_382.json" -> "/imports"
          "domain_contract_writes_ex_1591.json" -> "/writes/relationships/links/domain"
          "domain_join_conditions_ex_325.json" -> "/source/associations/price"
          "domain_shorthand_computed_ex_150.json" -> "/source/columns/refund_days/computed"
          "write_shared_contract_ex_43.json" -> "/writes/row_revision"
          "write_shared_contract_ex_51.json" -> "/writes/host_bound_fields/modified_by"
          "write_shared_contract_ex_79.json" -> "/writes/unique_keys/cert_owner_name"
          _ -> "/query_library/segment_picker_groups/state"
        end

      assert Enum.any?(result["errors"], &(&1["pointer"] == expected)), file
      refute result["valid"], file
    end
  end

  defp cli(host, args),
    do:
      System.cmd("mix", ["selecto.domain.check", "--format", "json" | args],
        cd: host,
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
