defmodule ServiceB.MixProject do
  use Mix.Project

  def project do
    [
      app: :service_b,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.18",
      # The fast tests start only the processes they need: no database, no HTTP port.
      aliases: [test: "test --no-start"],
      deps: deps()
    ]
  end

  def application, do: [mod: {ServiceB.Application, []}, extra_applications: [:logger]]

  defp deps do
    [
      {:token_auth, in_umbrella: true},
      {:phoenix, "~> 1.8.0"},
      {:bandit, "~> 1.16"}
    ]
  end
end
