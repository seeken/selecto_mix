defmodule Mix.Tasks.Selecto.InstallTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "installation pins the runtime and views used by the generators" do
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

      deps = Mix.Project.in_project(:host, directory, fn _ -> Mix.Project.config()[:deps] end)

      for app <- [:selecto, :selecto_db_postgresql, :selecto_views] do
        assert {^app, opts} = List.keyfind(deps, app, 0)
        assert opts[:github] == "seeken/#{app}"
        assert opts[:ref] =~ ~r/\A[0-9a-f]{40}\z/
        assert opts[:override]
      end

      assert {:postgrex, "~> 0.22"} in deps
      assert File.read!("assets/js/app.js") =~ "selecto_views"
    end)
  end
end
