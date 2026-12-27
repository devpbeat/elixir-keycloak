defmodule ServiceB.Router do
  use Phoenix.Router, helpers: false
  import ServiceB.Auth

  pipeline :reports do
    plug :authenticate
    plug :require_role, "reports:read"
  end

  get "/health", ServiceB.HealthController, :show

  scope "/api" do
    pipe_through :reports
    get "/reports", ServiceB.ReportController, :index
  end
end
