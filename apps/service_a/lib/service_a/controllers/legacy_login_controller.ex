defmodule ServiceA.LegacyLoginController do
  use Phoenix.Controller, formats: [:json]

  alias ServiceA.LegacyLogin
  alias TokenAuth.Http

  def create(conn, %{"email" => email, "password" => password})
      when is_binary(email) and is_binary(password) do
    case LegacyLogin.login(email, password) do
      {:ok, token} ->
        json(conn, %{token: token})

      {:error, :invalid_credentials} ->
        Http.error(conn, 401, "invalid_credentials", "Wrong email or password.")

      {:error, :disabled} ->
        Http.error(conn, 410, "legacy_login_disabled", "Sign in with Keycloak.")
    end
  end

  def create(conn, _params),
    do: Http.error(conn, 400, "bad_request", "email and password are required.")
end
