defmodule ServiceA.AuthUsage do
  @moduledoc """
  Counts how each credential is used, to know when the legacy login can be turned off.

  Every use emits a log line with the user id, which tells who still has to migrate, and a
  `[:service_a, :auth]` telemetry event, ready for a metrics exporter. The counters behind
  `counts/0` are per node and start from zero on each restart.
  """

  require Logger

  @methods [legacy_login: 1, legacy: 2, keycloak: 3]

  def init, do: :persistent_term.put(__MODULE__, :counters.new(length(@methods), []))

  def record(method, user_id) do
    :counters.add(:persistent_term.get(__MODULE__), Keyword.fetch!(@methods, method), 1)
    :telemetry.execute([:service_a, :auth], %{count: 1}, %{method: method})
    Logger.info("authenticated method=#{method} user_id=#{user_id}")
  end

  def counts do
    counters = :persistent_term.get(__MODULE__)
    Map.new(@methods, fn {method, index} -> {method, :counters.get(counters, index)} end)
  end
end
