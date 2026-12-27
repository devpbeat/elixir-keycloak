defmodule TokenAuth.MixProject do
  use Mix.Project

  def project do
    [
      app: :token_auth,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.18",
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto, :public_key]]

  defp deps do
    [
      {:jose, "~> 1.11"},
      {:plug, "~> 1.21"},
      {:req, "~> 0.7"}
    ]
  end
end
