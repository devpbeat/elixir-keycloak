defmodule TokenAuth.JwksCache do
  @moduledoc """
  Keeps an issuer's public signing keys in memory.

    * Known `kid`: read from ETS, without going through this process.
    * Unknown `kid`: one refresh, because the issuer may have rotated its keys. After any
      attempt, successful or not, there is no other until `:cooldown_ms` has passed. Made-up
      `kid` values therefore cost the issuer at most one request per cooldown.
    * Every `:refresh_ms` the set is replaced, so keys the issuer withdrew stop working here.

  If a refresh fails the previous keys are kept: an issuer outage does not log everyone out.
  """

  use GenServer
  require Logger

  @http_timeout 3_000
  # Longer than one HTTP attempt, so callers get an answer instead of a timeout.
  @call_timeout 15_000

  @type fetcher :: (-> {:ok, [map()]} | {:error, term()})

  @doc "Options: `:name`, `:fetcher`, and optionally `:cooldown_ms` and `:refresh_ms`."
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: opts[:name])

  def child_spec(opts), do: %{id: opts[:name], start: {__MODULE__, :start_link, [opts]}}

  @spec fetch_key(atom(), String.t()) ::
          {:ok, JOSE.JWK.t()} | {:error, :unknown_key | :keys_unavailable}
  def fetch_key(cache, kid) do
    with :error <- lookup(cache, kid), do: GenServer.call(cache, {:find, kid}, @call_timeout)
  catch
    :exit, {:timeout, _call} -> {:error, :keys_unavailable}
  end

  @doc "A fetcher that reads the JWKS from `url`."
  @spec http_fetcher(String.t()) :: fetcher()
  def http_fetcher(url) do
    fn ->
      options = [
        retry: false,
        redirect: false,
        receive_timeout: @http_timeout,
        connect_options: [timeout: @http_timeout]
      ]

      case Req.get(url, options) do
        {:ok, %{status: 200, body: %{"keys" => keys}}} when is_list(keys) -> {:ok, keys}
        {:ok, %{status: status}} -> {:error, {:unexpected_response, status}}
        {:error, error} -> {:error, Exception.message(error)}
      end
    end
  end

  @impl true
  def init(opts) do
    table = :ets.new(opts[:name], [:named_table, :protected, read_concurrency: true])

    state = %{
      table: table,
      fetcher: Keyword.fetch!(opts, :fetcher),
      cooldown_ms: Keyword.get(opts, :cooldown_ms, 10_000),
      refresh_ms: Keyword.get(opts, :refresh_ms, 300_000),
      last_attempt: nil
    }

    {:ok, state, {:continue, :refresh}}
  end

  @impl true
  def handle_continue(:refresh, state), do: {:noreply, scheduled_refresh(state)}

  @impl true
  def handle_info(:refresh, state), do: {:noreply, scheduled_refresh(state)}

  @impl true
  def handle_call({:find, kid}, _from, state) do
    # Callers queue here, so an earlier one may already have brought the key.
    with :error <- lookup(state.table, kid) do
      state = if cooling_down?(state), do: state, else: refresh(state)
      {:reply, find_after_refresh(state.table, kid), state}
    else
      found -> {:reply, found, state}
    end
  end

  defp find_after_refresh(table, kid) do
    with :error <- lookup(table, kid) do
      if :ets.info(table, :size) == 0,
        do: {:error, :keys_unavailable},
        else: {:error, :unknown_key}
    end
  end

  defp lookup(table, kid) do
    case :ets.lookup(table, kid) do
      [{^kid, key}] -> {:ok, key}
      [] -> :error
    end
  end

  defp cooling_down?(%{last_attempt: nil}), do: false
  defp cooling_down?(state), do: now() - state.last_attempt < state.cooldown_ms

  defp scheduled_refresh(state) do
    Process.send_after(self(), :refresh, state.refresh_ms)
    refresh(state)
  end

  defp refresh(state) do
    with {:ok, keys} <- state.fetcher.(),
         [_ | _] = entries <- signing_keys(keys) do
      replace(state.table, entries)
    else
      [] -> Logger.error("jwks refresh failed: no signing keys in the response")
      {:error, reason} -> Logger.error("jwks refresh failed: #{inspect(reason)}")
    end

    %{state | last_attempt: now()}
  end

  # Only public signing keys. Keycloak also publishes an encryption key, and a symmetric
  # key ("oct") has no place in a public document.
  defp signing_keys(keys) do
    for %{"kid" => kid, "kty" => type, "use" => "sig"} = key <- keys,
        type in ["RSA", "EC"],
        jwk = parse(key) do
      {kid, jwk}
    end
  end

  # JOSE raises on malformed keys. One bad entry must not take the valid ones down with it.
  defp parse(key) do
    JOSE.JWK.from_map(key)
  rescue
    _ ->
      Logger.error("jwks: skipped malformed key kid=#{inspect(key["kid"])}")
      nil
  end

  # Insert before deleting, so readers never see an empty table.
  defp replace(table, entries) do
    current = MapSet.new(entries, &elem(&1, 0))
    :ets.insert(table, entries)

    for {kid, _key} <- :ets.tab2list(table), kid not in current, do: :ets.delete(table, kid)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
