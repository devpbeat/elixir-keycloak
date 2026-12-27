defmodule KeycloakMigration.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      start_permanent: Mix.env() == :prod,
      deps: [],
      aliases: [
        # The tests start only the processes they need.
        test: "test --no-start",
        "test.integration": "do --app integration test --no-start --only integration"
      ],
      releases: [
        service_a: [applications: [service_a: :permanent]],
        service_b: [applications: [service_b: :permanent]]
      ]
    ]
  end

  def cli, do: [preferred_envs: ["test.integration": :test]]
end
