defmodule ServiceA.ServiceBClient do
  require Logger

  @doc "`token` must be one issued for service B, not the user's original token."
  @spec reports(String.t()) :: {:ok, map()} | {:error, :forbidden | :unavailable}
  def reports(token) do
    url = Application.fetch_env!(:service_a, :service_b_url) <> "/api/reports"

    case Req.get(url,
           auth: {:bearer, token},
           retry: false,
           redirect: false,
           receive_timeout: 5_000
         ) do
      {:ok, %{status: 200, body: body}} ->
        {:ok, body}

      {:ok, %{status: 403}} ->
        {:error, :forbidden}

      {:ok, %{status: status}} ->
        Logger.error("service B failed: status=#{status}")
        {:error, :unavailable}

      {:error, error} ->
        Logger.error("service B failed: #{Exception.message(error)}")
        {:error, :unavailable}
    end
  end
end
