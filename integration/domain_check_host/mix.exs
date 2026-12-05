defmodule SelectoDomainCheckHost.MixProject do
  use Mix.Project
  def project do
    [app: :selecto_domain_check_host, version: "0.1.0", deps: [
      {:selecto, path: System.get_env("SELECTO_LIVE_SELECTO", "../../../selecto"), override: true},
      {:selecto_mix, path: "../.."}
    ]]
  end
end
