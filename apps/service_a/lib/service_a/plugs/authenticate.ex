defmodule ServiceA.Plugs.Authenticate do
  @moduledoc """
  Assigns `:current_user`. Controllers use nothing else and cannot tell the credential.

  A Keycloak token is also kept in `conn.private` for `ExchangeToken`. It is wrapped in a
  function so that inspecting the conn, for example in a crash report, does not print it.
  """

  @behaviour Plug

  import Plug.Conn
  alias ServiceA.Auth
  alias TokenAuth.Http

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    with {:ok, token} <- Http.bearer_token(conn),
         {:ok, method, user} <- Auth.authenticate(token) do
      conn
      |> delete_req_header("authorization")
      |> assign(:current_user, user)
      |> keep_exchangeable(method, token)
    else
      {:error, :account_not_linked} ->
        Http.error(
          conn,
          403,
          "account_not_linked",
          "This Keycloak account is not linked. Use POST /api/account/link."
        )

      {:error, reason} ->
        Http.reject(conn, reason)
    end
  end

  defp keep_exchangeable(conn, :keycloak, token),
    do: put_private(conn, :subject_token, fn -> token end)

  defp keep_exchangeable(conn, :legacy, _token), do: conn
end
