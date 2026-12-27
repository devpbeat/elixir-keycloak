defmodule ServiceA.Plugs.ExchangeToken do
  @moduledoc """
  Obtains a token for another service and leaves it in `conn.private.exchanged_token`,
  wrapped in a function.

  Legacy tokens stop here. Keycloak did not issue them, so it cannot exchange them, and any
  substitute (such as `client_credentials`) would lose the user's identity. The answer is
  403 and not 401 because the credential is valid; it just does not work on this route.
  """

  @behaviour Plug

  import Plug.Conn
  alias ServiceA.TokenExchange
  alias TokenAuth.Http

  @impl true
  def init(audience), do: audience

  @impl true
  def call(%{private: %{subject_token: subject_token}} = conn, audience) do
    case TokenExchange.exchange(subject_token.(), audience) do
      {:ok, token} ->
        put_private(conn, :exchanged_token, fn -> token end)

      {:error, :audience_not_available} ->
        Http.error(conn, 403, "forbidden", "You do not have access to #{audience}.")

      {:error, :subject_token_rejected} ->
        Http.reject(conn, :subject_token_rejected)

      {:error, :exchange_failed} ->
        Http.error(conn, 502, "token_exchange_failed", "Could not obtain access to #{audience}.")
    end
  end

  def call(conn, _audience) do
    Http.error(
      conn,
      403,
      "keycloak_login_required",
      "This route does not accept the legacy login. Sign in with Keycloak."
    )
  end
end
