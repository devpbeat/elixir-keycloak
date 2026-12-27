defmodule ServiceA.CurrentUser do
  @moduledoc """
  The authenticated user, identical for both kinds of credentials.

  Everything comes from the `users` table. In particular, permissions in service A are
  never read from the token, so switching to Keycloak cannot change what a user may do.
  """

  @enforce_keys [:id, :email, :name, :permissions]
  defstruct @enforce_keys

  def from_user(user), do: struct!(__MODULE__, Map.take(user, @enforce_keys))
end
