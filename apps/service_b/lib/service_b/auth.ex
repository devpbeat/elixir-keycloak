defmodule ServiceB.Auth do
  @moduledoc """
  Service B trusts Keycloak, never service A. It validates every token itself and only
  accepts its own audience, so the token the user gave to A is rejected here.
  """

  import Plug.Conn
  alias TokenAuth.{Http, JwksCache, Policy}

  @audience "service-b"

  def jwks_cache do
    {JwksCache, name: ServiceB.Jwks, fetcher: JwksCache.http_fetcher(config(:jwks_url))}
  end

  @doc "Plug: requires a valid token for this service."
  def authenticate(conn, _opts) do
    with {:ok, token} <- Http.bearer_token(conn),
         {:ok, :keycloak, claims} <- TokenAuth.verify(token, [policy()]) do
      assign(conn, :caller, %{
        user_id: claims["sub"],
        client_id: claims["azp"],
        roles: get_in(claims, ["resource_access", @audience, "roles"]) || []
      })
    else
      {:error, reason} -> Http.reject(conn, reason)
    end
  end

  @doc "Plug: requires one of this service's roles."
  def require_role(conn, role) do
    if role in conn.assigns.caller.roles,
      do: conn,
      else: Http.error(conn, 403, "forbidden", "The #{role} role is required.")
  end

  defp policy do
    %Policy{
      name: :keycloak,
      issuer: config(:issuer),
      algorithms: config(:algorithms),
      keys: {:jwks, ServiceB.Jwks},
      audience: @audience,
      token_type: "Bearer"
    }
  end

  defp config(key), do: :service_b |> Application.fetch_env!(:keycloak) |> Keyword.fetch!(key)
end
