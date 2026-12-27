defmodule ServiceB.ReportController do
  use Phoenix.Controller, formats: [:json]

  def index(conn, _params) do
    caller = conn.assigns.caller

    json(conn, %{
      reports: [%{id: 1, title: "Monthly summary"}],
      requested_by: caller.user_id,
      through_client: caller.client_id
    })
  end
end
