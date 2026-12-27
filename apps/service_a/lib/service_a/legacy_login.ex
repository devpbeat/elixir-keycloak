defmodule ServiceA.LegacyLogin do
  @moduledoc """
  The login being retired: email and password in exchange for an HS256 JWT.

  Everything specific to it is here, so retiring it for good means deleting this module
  and following the compiler.
  """

  alias ServiceA.{Accounts, AuthUsage}
  alias TokenAuth.Policy

  @issuer "legacy-app"
  @algorithm "HS256"
  @lifetime_seconds 3600

  def enabled?, do: config(:enabled)

  @spec login(String.t(), String.t()) :: {:ok, String.t()} | {:error, atom()}
  def login(email, password) do
    with true <- enabled?() || {:error, :disabled},
         {:ok, user} <- Accounts.verify_password(email, password) do
      AuthUsage.record(:legacy_login, user.id)
      {:ok, issue_token(user)}
    end
  end

  # The old tokens never had `aud` or `typ`, and existing clients still hold them.
  def policy do
    %Policy{
      name: :legacy,
      issuer: @issuer,
      algorithms: [@algorithm],
      keys: {:secret, config(:jwt_secret)},
      audience: :unchecked,
      token_type: :unchecked
    }
  end

  defp issue_token(user) do
    now = System.system_time(:second)

    claims = %{
      "iss" => @issuer,
      "sub" => to_string(user.id),
      "iat" => now,
      "exp" => now + @lifetime_seconds
    }

    {_, token} =
      config(:jwt_secret)
      |> JOSE.JWK.from_oct()
      |> JOSE.JWT.sign(%{"alg" => @algorithm, "typ" => "JWT"}, claims)
      |> JOSE.JWS.compact()

    token
  end

  defp config(key), do: :service_a |> Application.fetch_env!(:legacy_login) |> Keyword.fetch!(key)
end
