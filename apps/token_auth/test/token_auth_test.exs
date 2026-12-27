defmodule TokenAuthTest do
  use ExUnit.Case, async: true

  alias TokenAuth.{JwksCache, Policy}

  @issuer "https://keycloak.test/realms/demo"
  @legacy_issuer "legacy-app"
  @legacy_secret String.duplicate("s", 32)

  setup_all do
    %{key: rsa_key(), other_key: rsa_key()}
  end

  setup %{key: key} do
    cache = :"jwks_#{System.unique_integer([:positive])}"
    start_supervised!({JwksCache, name: cache, fetcher: fn -> {:ok, [public(key, "k1")]} end})

    keycloak = %Policy{
      name: :keycloak,
      issuer: @issuer,
      algorithms: ["RS256"],
      keys: {:jwks, cache},
      audience: "service-a",
      token_type: "Bearer"
    }

    legacy = %Policy{
      name: :legacy,
      issuer: @legacy_issuer,
      algorithms: ["HS256"],
      keys: {:secret, @legacy_secret},
      audience: :unchecked,
      token_type: :unchecked
    }

    %{policies: [keycloak, legacy]}
  end

  test "accepts a valid token", %{key: key, policies: policies} do
    assert {:ok, :keycloak, %{"sub" => "user-1"}} =
             TokenAuth.verify(sign(claims(), key), policies)
  end

  test "accepts the audience inside a list", %{key: key, policies: policies} do
    token = sign(claims(%{"aud" => ["other", "service-a"]}), key)
    assert {:ok, :keycloak, _} = TokenAuth.verify(token, policies)
  end

  test "rejects invalid claims", %{key: key, policies: policies} do
    now = System.system_time(:second)

    for {change, reason} <- [
          {%{"exp" => now - 60}, :expired},
          {%{"exp" => nil}, :expired},
          {%{"nbf" => now + 60}, :not_yet_valid},
          {%{"iss" => "https://evil.test"}, :unknown_issuer},
          {%{"iss" => nil}, :unknown_issuer},
          {%{"aud" => "service-b"}, :wrong_audience},
          {%{"aud" => nil}, :wrong_audience},
          {%{"typ" => "ID"}, :wrong_token_type},
          {%{"typ" => "Refresh"}, :wrong_token_type},
          {%{"typ" => nil}, :wrong_token_type},
          {%{"sub" => nil}, :missing_subject},
          {%{"sub" => ""}, :missing_subject},
          {%{"sub" => 1}, :missing_subject}
        ] do
      assert {change, TokenAuth.verify(sign(claims(change), key), policies)} ==
               {change, {:error, reason}}
    end
  end

  test "tolerates a small clock difference", %{key: key, policies: policies} do
    now = System.system_time(:second)
    assert {:ok, _, _} = TokenAuth.verify(sign(claims(%{"exp" => now - 3}), key), policies)
    assert {:ok, _, _} = TokenAuth.verify(sign(claims(%{"nbf" => now + 3}), key), policies)
  end

  test "rejects a token signed with another key under a known kid", context do
    token = sign(claims(), context.other_key)
    assert {:error, :invalid_signature} = TokenAuth.verify(token, context.policies)
  end

  test "rejects a payload changed after signing", %{key: key, policies: policies} do
    [header, _payload, signature] = String.split(sign(claims(), key), ".")
    token = Enum.join([header, encode(claims(%{"sub" => "admin"})), signature], ".")
    assert {:error, :invalid_signature} = TokenAuth.verify(token, policies)
  end

  test "rejects alg none", %{policies: policies} do
    for alg <- ["none", "None", "NONE"] do
      token = encode(%{"alg" => alg, "kid" => "k1"}) <> "." <> encode(claims()) <> "."
      assert {:error, :algorithm_not_allowed} = TokenAuth.verify(token, policies)
    end
  end

  test "rejects HS256 signed with the public key", %{key: key, policies: policies} do
    {_, pem} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_pem()
    token = sign(claims(), JOSE.JWK.from_oct(pem), %{"alg" => "HS256", "kid" => "k1"})
    assert {:error, :algorithm_not_allowed} = TokenAuth.verify(token, policies)
  end

  test "never tries another issuer's key or algorithm", %{key: key, policies: policies} do
    legacy_key = JOSE.JWK.from_oct(@legacy_secret)

    keycloak_issuer = sign(claims(), legacy_key, %{"alg" => "HS256", "kid" => "k1"})
    assert {:error, :algorithm_not_allowed} = TokenAuth.verify(keycloak_issuer, policies)

    legacy_issuer = sign(claims(%{"iss" => @legacy_issuer}), key)
    assert {:error, :algorithm_not_allowed} = TokenAuth.verify(legacy_issuer, policies)
  end

  test "accepts a legacy token through its own policy", %{policies: policies} do
    token =
      sign(claims(%{"iss" => @legacy_issuer}), JOSE.JWK.from_oct(@legacy_secret), %{
        "alg" => "HS256"
      })

    assert {:ok, :legacy, _} = TokenAuth.verify(token, policies)
  end

  test "rejects an unknown or missing kid", %{key: key, policies: policies} do
    for header <- [
          %{"alg" => "RS256", "kid" => "made-up"},
          %{"alg" => "RS256"},
          %{"alg" => "RS256", "kid" => 1}
        ] do
      assert {:error, :unknown_key} = TokenAuth.verify(sign(claims(), key, header), policies)
    end
  end

  test "rejects malformed input without raising", %{policies: policies} do
    for token <- [
          "",
          "a",
          "a.b.c",
          "...",
          "e30.e30.e30",
          encode([]) <> "." <> encode([]) <> ".",
          "é.é.é"
        ] do
      assert {:error, _} = TokenAuth.verify(token, policies)
    end
  end

  test "a policy does not reveal its secret when inspected", %{policies: policies} do
    refute inspect(policies) =~ @legacy_secret
  end

  defp claims(changes \\ %{}) do
    %{
      "iss" => @issuer,
      "aud" => "service-a",
      "sub" => "user-1",
      "typ" => "Bearer",
      "exp" => System.system_time(:second) + 60
    }
    |> Map.merge(changes)
    |> Map.reject(fn {_claim, value} -> is_nil(value) end)
  end

  defp rsa_key, do: JOSE.JWK.generate_key({:rsa, 2048})

  defp public(key, kid) do
    {_, map} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    Map.merge(map, %{"kid" => kid, "use" => "sig"})
  end

  defp sign(claims, key, header \\ %{"alg" => "RS256", "kid" => "k1"}) do
    {_, token} = key |> JOSE.JWT.sign(header, claims) |> JOSE.JWS.compact()
    token
  end

  defp encode(term), do: term |> JSON.encode!() |> Base.url_encode64(padding: false)
end
