defmodule ServiceA.UserController do
  use Phoenix.Controller, formats: [:json]

  def show(conn, _params), do: json(conn, Map.from_struct(conn.assigns.current_user))
end
