defmodule ServiceA.Application do
  use Application

  @impl true
  def start(_type, _args) do
    ServiceA.AuthUsage.init()

    children = [ServiceA.Repo, ServiceA.Auth.jwks_cache(), ServiceA.Endpoint]
    Supervisor.start_link(children, strategy: :one_for_one, name: ServiceA.Supervisor)
  end
end
