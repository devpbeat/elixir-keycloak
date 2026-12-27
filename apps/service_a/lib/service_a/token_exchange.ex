defmodule ServiceA.TokenExchange do
  @moduledoc """
  Standard token exchange (RFC 8693), performed by Keycloak.

  Service A authenticates as itself and hands over the user's token. Keycloak answers with
  a token for the same user and another audience. `audience` only filters: Keycloak refuses
  it unless the user has a role in that service and service A may request it.
  """

  require Logger

  @grant_type "urn:ietf:params:oauth:grant-type:token-exchange"
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  @spec exchange(String.t(), String.t()) ::
          {:ok, String.t()}
          | {:error, :audience_not_available | :subject_token_rejected | :exchange_failed}
  def exchange(subject_token, audience) do
    config = Application.fetch_env!(:service_a, :keycloak)

    request = [
      auth: {:basic, "#{config[:client_id]}:#{config[:client_secret]}"},
      form: [
        grant_type: @grant_type,
        subject_token: subject_token,
        subject_token_type: @access_token,
        requested_token_type: @access_token,
        audience: audience
      ],
      retry: false,
      redirect: false,
      receive_timeout: 5_000
    ]

    case Req.post(config[:token_url], request) do
      {:ok,
       %{status: 200, body: %{"access_token" => token, "issued_token_type" => @access_token}}} ->
        {:ok, token}

      {:ok, %{status: status, body: body}} ->
        failure(status, body)

      {:error, error} ->
        Logger.error("token exchange failed: #{Exception.message(error)}")
        {:error, :exchange_failed}
    end
  end

  # Keycloak answers `invalid_request` in both cases and only the description differs. If a
  # new version rewords it the result is a 502, never access; the integration tests notice.
  defp failure(400, %{"error_description" => "Requested audience not available" <> _}),
    do: {:error, :audience_not_available}

  # The token was valid here, but its session was closed or it has just expired.
  defp failure(400, %{"error_description" => "Invalid token"}),
    do: {:error, :subject_token_rejected}

  defp failure(status, body) do
    code = if is_map(body), do: body["error"]
    Logger.error("token exchange failed: status=#{status} error=#{inspect(code)}")
    {:error, :exchange_failed}
  end
end
