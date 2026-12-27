defmodule KeycloakMigration.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      start_permanent: Mix.env() == :prod,
      deps: [],
      releases: [
        service_a: [applications: [service_a: :permanent]],
        service_b: [applications: [service_b: :permanent]]
      ]
    ]
  end
end
