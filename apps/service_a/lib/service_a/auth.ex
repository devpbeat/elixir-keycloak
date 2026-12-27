defmodule ServiceA.Auth do
  @moduledoc """
  Accepts two kinds of tokens during the migration and resolves both to a `CurrentUser`.

  `TokenAuth` chooses the policy by issuer. With the legacy login turned off its policy is
  not in the list, so legacy tokens come from an unknown issuer and are rejected.
  """

  alias ServiceA.{Accounts, AuthUsage, CurrentUser, LegacyLogin}
  alias TokenAuth.{JwksCache, Policy}

  @audience "service-a"

  def jwks_cache do
    {JwksCache, name: ServiceA.Jwks, fetcher: JwksCache.http_fetcher(config(:jwks_url))}
  end

  @spec authenticate(String.t()) ::
          {:ok, :keycloak | :legacy, %CurrentUser{}} | {:error, atom()}
  def authenticate(token) do
    with {:ok, method, claims} <- TokenAuth.verify(token, policies()),
         {:ok, user} <- find_user(method, claims) do
      AuthUsage.record(method, user.id)
      {:ok, method, CurrentUser.from_user(user)}
    end
  end

  @doc "Verifies a Keycloak token without requiring a linked account. Only for linking one."
  def verify_keycloak(token) do
    with {:ok, :keycloak, claims} <- TokenAuth.verify(token, [keycloak_policy()]),
         do: {:ok, claims}
  end

  defp policies do
    if LegacyLogin.enabled?(),
      do: [keycloak_policy(), LegacyLogin.policy()],
      else: [keycloak_policy()]
  end

  defp keycloak_policy do
    %Policy{
      name: :keycloak,
      issuer: config(:issuer),
      algorithms: config(:algorithms),
      keys: {:jwks, ServiceA.Jwks},
      audience: @audience,
      token_type: "Bearer"
    }
  end

  # Only the stored link counts. The token's email is never looked at.
  defp find_user(:keycloak, %{"sub" => sub}) do
    case Accounts.get_by_keycloak_sub(sub) do
      nil -> {:error, :account_not_linked}
      user -> {:ok, user}
    end
  end

  defp find_user(:legacy, %{"sub" => id}) do
    case Accounts.get(id) do
      nil -> {:error, :unknown_user}
      user -> {:ok, user}
    end
  end

  defp config(key), do: :service_a |> Application.fetch_env!(:keycloak) |> Keyword.fetch!(key)
end
