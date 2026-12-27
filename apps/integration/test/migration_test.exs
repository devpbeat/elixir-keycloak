defmodule MigrationTest do
  @moduledoc """
  Runs against the real Keycloak and the real services. Nothing is mocked.

  The tests can be repeated without resetting the volumes. The only thing they change is
  linking Bob's account, and linking it again gives the same result.
  """

  use ExUnit.Case

  @moduletag :integration

  @exchange "urn:ietf:params:oauth:grant-type:token-exchange"
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  describe "Keycloak login" do
    test "opens service A" do
      assert %{status: 200, body: %{"email" => "alice@example.test"}} =
               get(service_a("/api/me"), keycloak_login("alice"))
    end

    test "ID tokens and refresh tokens are not access tokens" do
      tokens = keycloak_tokens("alice", scope: "openid")

      for type <- ["id_token", "refresh_token"] do
        assert get(service_a("/api/me"), tokens[type]).status == 401
      end
    end

    test "403 when the user lacks the permission" do
      assert get(service_a("/api/admin/auth-usage"), keycloak_login("alice")).status == 200

      assert %{status: 403, body: %{"error" => "forbidden"}} =
               get(service_a("/api/admin/auth-usage"), legacy_login("bob"))
    end
  end

  describe "token exchange" do
    test "changes the audience, keeps the user, and only the new token opens B" do
      original = keycloak_login("alice")
      assert %{status: 200, body: %{"access_token" => exchanged}} = exchange(original)

      before_exchange = claims(original)
      after_exchange = claims(exchanged)

      assert before_exchange["aud"] == "service-a"
      assert after_exchange["aud"] == "service-b"
      assert after_exchange["sub"] == before_exchange["sub"]
      assert after_exchange["azp"] == "service-a"

      assert get(service_b("/api/reports"), exchanged).status == 200
      assert get(service_b("/api/reports"), original).status == 401
      assert get(service_a("/api/me"), exchanged).status == 401
    end

    test "service A performs it to call B as the user" do
      token = keycloak_login("alice")
      sub = claims(token)["sub"]

      assert %{status: 200, body: body} = get(service_a("/api/reports"), token)
      assert %{"requested_by" => ^sub, "through_client" => "service-a"} = body
    end

    test "Keycloak refuses it for a user without a role in B" do
      token = keycloak_login("bob")
      assert %{status: 400, body: %{"error" => "invalid_request"}} = exchange(token)

      link_bob(token)

      assert %{status: 403, body: %{"error" => "forbidden"}} =
               get(service_a("/api/reports"), token)
    end

    test "401 when the Keycloak session was closed after issuing the token" do
      tokens = keycloak_tokens("alice")

      logout = [client_id: "demo-cli", refresh_token: tokens["refresh_token"]]
      assert Req.post!(keycloak("logout"), form: logout).status == 204

      assert get(service_a("/api/reports"), tokens["access_token"]).status == 401
    end
  end

  describe "legacy login" do
    test "keeps working, with the same response as always" do
      token = legacy_login("carol")

      assert %{status: 200, body: %{"email" => "carol@example.test"}} =
               get(service_a("/api/me"), token)
    end

    test "rejects a wrong password and an unknown email in the same way" do
      responses =
        for {email, password} <- [
              {"alice@example.test", "wrong"},
              {"nobody@example.test", password()}
            ] do
          response = post(service_a("/api/login"), %{email: email, password: password})
          {response.status, response.body}
        end

      assert [{401, %{"error" => "invalid_credentials"}} = first, first] = responses
    end

    test "a linked user is the same user through both logins" do
      legacy = get(service_a("/api/me"), legacy_login("alice"))
      keycloak = get(service_a("/api/me"), keycloak_login("alice"))

      assert {legacy.status, keycloak.status} == {200, 200}
      assert legacy.body == keycloak.body
    end

    test "gets a clear error on the route that needs the exchange" do
      assert %{status: 403, body: %{"error" => "keycloak_login_required"}} =
               get(service_a("/api/reports"), legacy_login("alice"))
    end

    test "its tokens do not open service B" do
      assert get(service_b("/api/reports"), legacy_login("alice")).status == 401
    end

    test "each use is counted" do
      admin = legacy_login("alice")
      before = get(service_a("/api/admin/auth-usage"), admin).body["since_start"]
      legacy_login("alice")
      later = get(service_a("/api/admin/auth-usage"), admin).body["since_start"]

      assert later["legacy_login"] == before["legacy_login"] + 1
      assert later["legacy"] == before["legacy"] + 1
    end

    test "is rejected when turned off, while Keycloak keeps working" do
      token = legacy_login("alice")
      assert get(service_a("/api/me"), token).status == 200
      assert get(legacy_off("/api/me"), token).status == 401

      credentials = %{email: "alice@example.test", password: password()}

      assert %{status: 410, body: %{"error" => "legacy_login_disabled"}} =
               post(legacy_off("/api/login"), credentials)

      assert get(legacy_off("/api/me"), keycloak_login("alice")).status == 200
    end
  end

  describe "account linking" do
    test "sharing an email does not give access to the legacy account" do
      token = keycloak_login("mallory")

      assert %{status: 403, body: %{"error" => "account_not_linked"}} =
               get(service_a("/api/me"), token)

      credentials = %{email: "carol@example.test", password: "guess"}
      assert post(service_a("/api/account/link"), credentials, token).status == 401
    end

    test "with both credentials, links accounts whose emails differ" do
      token = keycloak_login("bob")
      link_bob(token)

      assert %{status: 200, body: %{"email" => "bob@example.test"} = user} =
               get(service_a("/api/me"), token)

      assert get(service_a("/api/me"), legacy_login("bob")).body == user
    end

    test "an existing link is not replaced, on either side" do
      # Alice's legacy account is linked to another Keycloak account.
      alice = %{email: "alice@example.test", password: password()}

      assert %{status: 409, body: %{"error" => "already_linked"}} =
               post(service_a("/api/account/link"), alice, keycloak_login("mallory"))

      # Alice's Keycloak account is linked to another legacy account.
      carol = %{email: "carol@example.test", password: password()}

      assert %{status: 409, body: %{"error" => "already_linked"}} =
               post(service_a("/api/account/link"), carol, keycloak_login("alice"))
    end

    test "needs a Keycloak token" do
      bob = %{email: "bob@example.test", password: password()}
      assert post(service_a("/api/account/link"), bob).status == 401
      assert post(service_a("/api/account/link"), bob, legacy_login("bob")).status == 401
    end
  end

  defp keycloak_login(username), do: keycloak_tokens(username)["access_token"]

  defp keycloak_tokens(username, extra \\ []) do
    form = [
      grant_type: "password",
      client_id: "demo-cli",
      username: username,
      password: password()
    ]

    assert %{status: 200, body: body} = Req.post!(keycloak("token"), form: form ++ extra)
    body
  end

  defp exchange(token) do
    Req.post!(keycloak("token"),
      auth: {:basic, "service-a:" <> env("SERVICE_A_CLIENT_SECRET")},
      form: [
        grant_type: @exchange,
        subject_token: token,
        subject_token_type: @access_token,
        audience: "service-b"
      ]
    )
  end

  defp legacy_login(name) do
    credentials = %{email: "#{name}@example.test", password: password()}
    assert %{status: 200, body: %{"token" => token}} = post(service_a("/api/login"), credentials)
    token
  end

  defp link_bob(token) do
    credentials = %{email: "bob@example.test", password: password()}

    assert %{status: 200, body: %{"linked" => true}} =
             post(service_a("/api/account/link"), credentials, token)
  end

  defp get(url, token), do: Req.get!(url, auth: {:bearer, token}, retry: false)

  defp post(url, body, token \\ nil) do
    auth = if token, do: [auth: {:bearer, token}], else: []
    Req.post!(url, [json: body, retry: false] ++ auth)
  end

  # Reads the claims without verifying. The services are the ones being tested on that.
  defp claims(token) do
    [_, payload, _] = String.split(token, ".")
    payload |> Base.url_decode64!(padding: false) |> JSON.decode!()
  end

  defp service_a(path), do: env("SERVICE_A_URL") <> path
  defp service_b(path), do: env("SERVICE_B_URL") <> path
  defp legacy_off(path), do: env("SERVICE_A_LEGACY_OFF_URL") <> path

  defp keycloak(endpoint),
    do: env("KEYCLOAK_INTERNAL_URL") <> "/realms/migration/protocol/openid-connect/" <> endpoint

  defp password, do: env("DEMO_USER_PASSWORD")
  defp env(name), do: System.fetch_env!(name)
end
