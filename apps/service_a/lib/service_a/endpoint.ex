defmodule ServiceA.Endpoint do
  use Phoenix.Endpoint, otp_app: :service_a

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
  plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: JSON
  plug ServiceA.Router
end
