defmodule Integration.MixProject do
  use Mix.Project

  # Only tests. They talk over HTTP to the services started by docker compose.
  def project do
    [
      app: :integration,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.18",
      deps: [{:req, "~> 0.7"}]
    ]
  end

  def application, do: [extra_applications: [:logger]]
end
