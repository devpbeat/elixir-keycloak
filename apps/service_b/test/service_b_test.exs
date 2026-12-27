defmodule ServiceBTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  import Plug.Test
  import Plug.Conn, only: [put_req_header: 3, get_resp_header: 2]

  @issuer "https://keycloak.test/realms/demo"

  setup do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    {_, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    jwks = [Map.merge(public, %{"kid" => "k1", "use" => "sig"})]

    Application.put_env(:service_b, :keycloak, issuer: @issuer, algorithms: ["RS256"])
    start_supervised!({TokenAuth.JwksCache, name: ServiceB.Jwks, fetcher: fn -> {:ok, jwks} end})
    %{key: key}
  end

  test "200 with a token for service B and the role", %{key: key} do
    conn = get_reports(sign(claims(), key))
    assert conn.status == 200

    assert %{"requested_by" => "user-1", "through_client" => "service-a"} =
             JSON.decode!(conn.resp_body)
  end

  test "401 without a token" do
    conn = call(conn(:get, "/api/reports"))
    assert conn.status == 401
    assert get_resp_header(conn, "www-authenticate") == ["Bearer"]
  end

  test "401 with the user's original token, whose audience is service A", %{key: key} do
    assert get_reports(sign(claims(%{"aud" => "service-a"}), key)).status == 401
  end

  test "403 with a valid token without the role", %{key: key} do
    for access <- [
          %{},
          %{"service-b" => %{"roles" => ["other"]}},
          %{"service-a" => %{"roles" => ["reports:read"]}}
        ] do
      assert get_reports(sign(claims(%{"resource_access" => access}), key)).status == 403
    end
  end

  test "a rejected token is not logged", %{key: key} do
    token = sign(claims(%{"aud" => "service-a"}), key)
    log = capture_log(fn -> get_reports(token) end)

    assert log =~ "reason=wrong_audience"
    for part <- String.split(token, "."), do: refute(log =~ part)
  end

  defp get_reports(token),
    do:
      :get
      |> conn("/api/reports")
      |> put_req_header("authorization", "Bearer " <> token)
      |> call()

  defp call(conn), do: ServiceB.Router.call(conn, ServiceB.Router.init([]))

  defp claims(changes \\ %{}) do
    Map.merge(
      %{
        "iss" => @issuer,
        "aud" => "service-b",
        "azp" => "service-a",
        "sub" => "user-1",
        "typ" => "Bearer",
        "exp" => System.system_time(:second) + 60,
        "resource_access" => %{"service-b" => %{"roles" => ["reports:read"]}}
      },
      changes
    )
  end

  defp sign(claims, key) do
    {_, token} =
      key |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "k1"}, claims) |> JOSE.JWS.compact()

    token
  end
end
