defmodule ServiceA.MixProject do
  use Mix.Project

  def project do
    [
      app: :service_a,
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

  def application, do: [mod: {ServiceA.Application, []}, extra_applications: [:logger]]

  defp deps do
    [
      {:token_auth, in_umbrella: true},
      {:phoenix, "~> 1.8.0"},
      {:bandit, "~> 1.16"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, "~> 0.22"},
      {:bcrypt_elixir, "~> 3.3 or ~> 4.0"},
      {:telemetry, "~> 1.3"}
    ]
  end
end
