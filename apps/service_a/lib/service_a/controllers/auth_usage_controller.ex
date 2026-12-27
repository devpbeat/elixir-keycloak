defmodule ServiceA.AuthUsageController do
  use Phoenix.Controller, formats: [:json]

  def show(conn, _params) do
    json(conn, %{
      since_start: ServiceA.AuthUsage.counts(),
      unlinked_users: ServiceA.Accounts.count_unlinked()
    })
  end
end
