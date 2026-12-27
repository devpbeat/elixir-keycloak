defmodule ServiceA.Plugs.RequirePermission do
  @moduledoc "Answers 403 unless the current user has the given permission."

  @behaviour Plug

  @impl true
  def init(permission), do: permission

  @impl true
  def call(conn, permission) do
    if permission in conn.assigns.current_user.permissions,
      do: conn,
      else:
        TokenAuth.Http.error(conn, 403, "forbidden", "The #{permission} permission is required.")
  end
end
