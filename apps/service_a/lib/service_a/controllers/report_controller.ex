defmodule ServiceA.ReportController do
  use Phoenix.Controller, formats: [:json]

  alias ServiceA.ServiceBClient
  alias TokenAuth.Http

  def index(conn, _params) do
    case ServiceBClient.reports(conn.private.exchanged_token.()) do
      {:ok, reports} ->
        json(conn, reports)

      {:error, :forbidden} ->
        Http.error(conn, 403, "forbidden", "You do not have access to these reports.")

      {:error, :unavailable} ->
        Http.error(conn, 502, "service_b_unavailable", "Service B did not answer correctly.")
    end
  end
end
