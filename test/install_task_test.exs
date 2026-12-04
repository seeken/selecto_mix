defmodule Mix.Tasks.Selecto.InstallTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "installation uses beta Hex requirements for the runtime and views" do
    directory =
      Path.join(System.tmp_dir!(), "selecto-install-#{System.unique_integer([:positive])}")

    File.mkdir_p!(Path.join(directory, "assets/js"))
    on_exit(fn -> File.rm_rf!(directory) end)

    File.cd!(directory, fn ->
      File.write!("assets/js/app.js", "import {Socket} from \"phoenix\"\n")
      File.write!(".formatter.exs", "[inputs: [\"mix.exs\"]]\n")

      File.write!("mix.exs", """
      defmodule Host.MixProject do
        use Mix.Project
        def project, do: [app: :host, version: "0.1.0", deps: deps()]
        defp deps do
          [
            {:postgrex, "~> 0.22"}
          ]
        end
      end
      """)

      capture_io(fn ->
        igniter = Igniter.new()
        igniter = %{igniter | args: %{igniter.args | options: []}}
        assert %Igniter{warnings: []} = Mix.Tasks.Selecto.Install.igniter(igniter)
      end)

      deps = read_deps(directory)

      for app <- [:selecto, :selecto_db_postgresql, :selecto_views] do
        assert {^app, "~> 0.6.0"} = List.keyfind(deps, app, 0)
      end

      assert {:postgrex, "~> 0.22"} in deps
      assert File.read!("assets/js/app.js") =~ "selecto_views"
    end)
  end

  test "development mode defaults to seeken and writes vendor path dependencies" do
    in_host(fn directory ->
      output = capture_io(fn -> run_install(development_mode: true, check: true) end)

      for repo <- ["selecto", "selecto_db_postgresql", "selecto_views"] do
        assert output =~ "https://github.com/seeken/#{repo}.git"
        File.mkdir_p!(Path.join("vendor", repo))
      end

      capture_io(fn -> run_install(development_mode: true) end)
      deps = read_deps(directory)

      for app <- [:selecto, :selecto_db_postgresql, :selecto_views] do
        assert {^app, opts} = List.keyfind(deps, app, 0)
        assert opts[:path] == "./vendor/#{app}"
        assert opts[:override]
      end
    end)
  end

  test "postgis reports its release boundary without adding a stale dependency" do
    in_host(fn directory ->
      output = capture_io(fn -> run_install(postgis: true) end)
      assert output =~ "PostGIS is outside the 0.6.0 beta"
      deps = read_deps(directory)
      refute List.keymember?(deps, :selecto_db_postgresql_postgis, 0)
      refute File.read!("mix.exs") =~ "a907a6e"
    end)
  end

  defp run_install(options) do
    igniter = Igniter.new()
    igniter = %{igniter | args: %{igniter.args | options: options}}
    assert %Igniter{warnings: []} = Mix.Tasks.Selecto.Install.igniter(igniter)
  end

  defp read_deps(directory) do
    ast = directory |> Path.join("mix.exs") |> File.read!() |> Code.string_to_quoted!()

    {_ast, deps} =
      Macro.prewalk(ast, nil, fn
        {:defp, _, [{:deps, _, _}, [do: body]]} = node, _ -> {node, body}
        node, acc -> {node, acc}
      end)

    {value, []} = Code.eval_quoted(deps)
    value
  end

  defp in_host(fun) do
    directory =
      Path.join(System.tmp_dir!(), "selecto-install-#{System.unique_integer([:positive])}")

    File.mkdir_p!(Path.join(directory, "assets/js"))
    on_exit(fn -> File.rm_rf!(directory) end)

    File.cd!(directory, fn ->
      File.write!("assets/js/app.js", "import {Socket} from \"phoenix\"\n")
      File.write!(".formatter.exs", "[inputs: [\"mix.exs\"]]\n")

      File.write!("mix.exs", """
      defmodule Host.MixProject do
        use Mix.Project
        def project, do: [app: :host, version: "0.1.0", deps: deps()]
        defp deps do
          [
            {:postgrex, "~> 0.22"}
          ]
        end
      end
      """)

      fun.(directory)
    end)
  end
end
