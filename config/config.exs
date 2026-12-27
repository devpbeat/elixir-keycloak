import Config

config :logger, :default_formatter, format: "$time [$level] $message\n"

config :phoenix,
  json_library: JSON,
  # Applies to any parameter whose name contains one of these words.
  filter_parameters: ["password", "token", "secret"]

for {app, module} <- [service_a: ServiceA, service_b: ServiceB] do
  config app, Module.concat(module, Endpoint),
    adapter: Bandit.PhoenixAdapter,
    render_errors: [formats: [json: Module.concat(module, ErrorJSON)], layout: false]

  # The algorithms are decided here and never by the token.
  config app, :keycloak, algorithms: ["RS256"]
end

config :service_a, ecto_repos: [ServiceA.Repo]

if config_env() == :prod, do: config(:logger, level: :info)
