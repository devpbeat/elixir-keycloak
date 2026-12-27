defmodule TokenAuth.JwksCacheTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  alias TokenAuth.JwksCache

  setup_all do
    {_, map} =
      {:rsa, 2048} |> JOSE.JWK.generate_key() |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    %{jwk: Map.put(map, "use", "sig")}
  end

  # The issuer is an Agent holding the current response and the number of requests received.
  setup do
    issuer = start_supervised!({Agent, fn -> {{:ok, []}, 0} end})
    %{issuer: issuer}
  end

  test "fetches once and then answers from memory", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 0)

    for _ <- 1..20, do: assert({:ok, _} = JwksCache.fetch_key(cache, "k1"))
    assert requests(context) == 1
  end

  test "picks up a rotated key and drops the withdrawn one", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 0)
    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")

    publish(context, ["k2"])
    assert {:ok, _} = JwksCache.fetch_key(cache, "k2")
    assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "k1")
  end

  test "made-up kids do not flood the issuer, not even concurrently", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 60_000)

    results =
      1..200
      |> Task.async_stream(&JwksCache.fetch_key(cache, "made-up-#{&1}"), max_concurrency: 50)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.uniq(results) == [{:error, :unknown_key}]
    assert requests(context) == 1
    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")
  end

  test "refreshes again once the cooldown has passed", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 50)
    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")

    publish(context, ["k1", "k2"])
    Process.sleep(60)
    assert {:ok, _} = JwksCache.fetch_key(cache, "k2")
    assert requests(context) == 2
  end

  test "withdrawn keys disappear with the periodic refresh", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 60_000, refresh_ms: 20)
    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")

    publish(context, ["k2"])
    Process.sleep(100)
    assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "k1")
  end

  test "keeps the known keys when the issuer fails", context do
    cache = start_cache(context, ["k1"], cooldown_ms: 0)
    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")

    respond(context, {:error, :timeout})

    assert capture_log(fn ->
             assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "k2")
           end) =~ "jwks refresh failed"

    assert {:ok, _} = JwksCache.fetch_key(cache, "k1")
  end

  test "reports that there are no keys at all, and recovers", context do
    capture_log(fn ->
      respond(context, {:error, :timeout})
      cache = start_cache(context, nil, cooldown_ms: 0)
      assert {:error, :keys_unavailable} = JwksCache.fetch_key(cache, "k1")

      publish(context, ["k1"])
      assert {:ok, _} = JwksCache.fetch_key(cache, "k1")
    end)
  end

  test "ignores encryption and symmetric keys", context do
    keys = [
      Map.merge(context.jwk, %{"kid" => "sig"}),
      Map.merge(context.jwk, %{"kid" => "enc", "use" => "enc"}),
      %{"kid" => "oct", "kty" => "oct", "k" => "c2VjcmV0", "use" => "sig"}
    ]

    respond(context, {:ok, keys})
    cache = start_cache(context, nil, cooldown_ms: 60_000)

    assert {:ok, _} = JwksCache.fetch_key(cache, "sig")
    assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "enc")
    assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "oct")
  end

  test "skips a malformed key and keeps the valid ones", context do
    broken = Map.merge(context.jwk, %{"kid" => "broken", "n" => "!!"})
    respond(context, {:ok, [broken, Map.put(context.jwk, "kid", "k1")]})

    log =
      capture_log(fn ->
        cache = start_cache(context, nil, cooldown_ms: 60_000)
        assert {:ok, _} = JwksCache.fetch_key(cache, "k1")
        assert {:error, :unknown_key} = JwksCache.fetch_key(cache, "broken")
      end)

    assert log =~ "broken"
  end

  defp start_cache(context, kids, opts) do
    if kids, do: publish(context, kids)
    issuer = context.issuer

    fetcher = fn ->
      Agent.get_and_update(issuer, fn {response, count} -> {response, {response, count + 1}} end)
    end

    name = :"cache_#{System.unique_integer([:positive])}"
    start_supervised!({JwksCache, [name: name, fetcher: fetcher] ++ opts})
    name
  end

  defp publish(context, kids),
    do: respond(context, {:ok, Enum.map(kids, &Map.put(context.jwk, "kid", &1))})

  defp respond(context, response),
    do: Agent.update(context.issuer, fn {_, count} -> {response, count} end)

  defp requests(context), do: Agent.get(context.issuer, &elem(&1, 1))
end
