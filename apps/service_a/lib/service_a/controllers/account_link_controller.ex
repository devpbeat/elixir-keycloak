defmodule ServiceA.AccountLinkController do
  @moduledoc """
  Links the caller's legacy and Keycloak accounts.

  It needs proof of both: a Keycloak token in the header and the legacy password in the
  body. A legacy token is not enough, because the link is permanent and a stolen token
  would then be worth the whole account.
  """

  use Phoenix.Controller, formats: [:json]

  require Logger
  alias ServiceA.{Accounts, Auth, LegacyLogin}
  alias TokenAuth.Http

  def create(conn, %{"email" => email, "password" => password})
      when is_binary(email) and is_binary(password) do
    with true <- LegacyLogin.enabled?() || {:error, :disabled},
         {:ok, token} <- Http.bearer_token(conn),
         {:ok, %{"sub" => sub}} <- Auth.verify_keycloak(token),
         {:ok, user} <- Accounts.verify_password(email, password),
         {:ok, user} <- Accounts.link_keycloak(user.id, sub) do
      Logger.info("account linked user_id=#{user.id}")
      json(conn, %{linked: true})
    else
      {:error, :disabled} ->
        Http.error(conn, 410, "legacy_login_disabled", "Legacy passwords are no longer accepted.")

      {:error, :invalid_credentials} ->
        Http.error(conn, 401, "invalid_credentials", "Wrong email or password.")

      {:error, :already_linked} ->
        Http.error(conn, 409, "already_linked", "One of the accounts already has another link.")

      {:error, reason} ->
        Http.reject(conn, reason)
    end
  end

  def create(conn, _params),
    do: Http.error(conn, 400, "bad_request", "email and password are required.")
end
