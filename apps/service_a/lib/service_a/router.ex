defmodule ServiceA.Router do
  use Phoenix.Router, helpers: false

  alias ServiceA.Plugs.{Authenticate, ExchangeToken, RequirePermission}

  pipeline :authenticated do
    plug Authenticate
  end

  pipeline :admin do
    plug RequirePermission, "admin"
  end

  pipeline :service_b do
    plug ExchangeToken, "service-b"
  end

  get "/health", ServiceA.HealthController, :show

  scope "/api", ServiceA do
    post "/login", LegacyLoginController, :create
    post "/account/link", AccountLinkController, :create
  end

  scope "/api", ServiceA do
    pipe_through :authenticated
    get "/me", UserController, :show
  end

  scope "/api", ServiceA do
    pipe_through [:authenticated, :service_b]
    get "/reports", ReportController, :index
  end

  scope "/api/admin", ServiceA do
    pipe_through [:authenticated, :admin]
    get "/auth-usage", AuthUsageController, :show
  end
end
