defmodule ServiceATest do
  @moduledoc """
  What can be checked without a database. The rest of the legacy login, and the exchange,
  are covered against the real services in apps/integration.
  """

  use ExUnit.Case

  import Plug.Test
  import Plug.Conn, only: [assign: 3, put_req_header: 3]

  alias ServiceA.CurrentUser
  alias ServiceA.Plugs.{ExchangeToken, RequirePermission}

  @secret String.duplicate("s", 32)

  setup do
    Application.put_env(:service_a, :keycloak,
      issuer: "https://keycloak.test/realms/demo",
      algorithms: ["RS256"]
    )

    Application.put_env(:service_a, :legacy_login, enabled: false, jwt_secret: @secret)
    start_supervised!({TokenAuth.JwksCache, name: ServiceA.Jwks, fetcher: fn -> {:ok, []} end})
    :ok
  end

  describe "with the legacy login turned off" do
    test "nobody can log in or link an account" do
      for path <- ["/api/login", "/api/account/link"] do
        conn = call(conn(:post, path, %{"email" => "a@example.test", "password" => "x"}))
        assert {conn.status, error(conn)} == {410, "legacy_login_disabled"}
      end
    end

    test "legacy tokens issued before are rejected" do
      claims = %{"iss" => "legacy-app", "sub" => "1", "exp" => System.system_time(:second) + 60}

      {_, token} =
        @secret
        |> JOSE.JWK.from_oct()
        |> JOSE.JWT.sign(%{"alg" => "HS256"}, claims)
        |> JOSE.JWS.compact()

      conn =
        :get |> conn("/api/me") |> put_req_header("authorization", "Bearer " <> token) |> call()

      assert {conn.status, error(conn)} == {401, "unauthorized"}
    end
  end

  test "401 without a token" do
    assert call(conn(:get, "/api/me")).status == 401
  end

  test "400 when login parameters are missing or are not text" do
    for params <- [%{}, %{"email" => "a@example.test"}, %{"email" => %{}, "password" => []}] do
      assert call(conn(:post, "/api/login", params)).status == 400
    end
  end

  test "a NUL character in the credentials is a failed login, not an error" do
    Application.put_env(:service_a, :legacy_login, enabled: true, jwt_secret: @secret)

    for {email, password} <- [{"a\0b@example.test", "x"}, {"a@example.test", "x\0y"}] do
      conn = call(conn(:post, "/api/login", %{"email" => email, "password" => password}))
      assert {conn.status, error(conn)} == {401, "invalid_credentials"}
    end
  end

  test "403 without the required permission" do
    conn = assign(conn(:get, "/"), :current_user, user(["other"]))
    assert %{status: 403, halted: true} = RequirePermission.call(conn, "admin")

    conn = assign(conn(:get, "/"), :current_user, user(["admin"]))
    refute RequirePermission.call(conn, "admin").halted
  end

  test "a request without a Keycloak token never reaches the exchange" do
    conn = ExchangeToken.call(conn(:get, "/"), "service-b")
    assert {conn.status, conn.halted, error(conn)} == {403, true, "keycloak_login_required"}
  end

  defp call(conn), do: ServiceA.Router.call(conn, ServiceA.Router.init([]))
  defp error(conn), do: JSON.decode!(conn.resp_body)["error"]

  defp user(permissions),
    do: %CurrentUser{id: 1, email: "a@example.test", name: "A", permissions: permissions}
end
