defmodule ServiceB.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [ServiceB.Auth.jwks_cache(), ServiceB.Endpoint]
    Supervisor.start_link(children, strategy: :one_for_one, name: ServiceB.Supervisor)
  end
end
