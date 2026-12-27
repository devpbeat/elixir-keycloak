defmodule TokenAuth.Http do
  @moduledoc "Bearer token extraction and JSON errors, shared by the services' plugs."

  import Plug.Conn
  require Logger

  @doc "Reads the token from the `authorization` header, the only place where it is accepted."
  @spec bearer_token(Plug.Conn.t()) :: {:ok, String.t()} | {:error, :missing_token}
  def bearer_token(conn) do
    with [value] <- get_req_header(conn, "authorization"),
         [scheme, token] <- String.split(value, " ", parts: 2),
         "bearer" <- String.downcase(scheme) do
      {:ok, String.trim(token)}
    else
      _ -> {:error, :missing_token}
    end
  end

  @doc """
  Answers a request whose token was not accepted.

  The precise reason goes to the log, never the token. The caller only learns that the
  token is invalid. Having no keys at all is our failure and not the caller's, hence 503.
  """
  @spec reject(Plug.Conn.t(), atom()) :: Plug.Conn.t()
  def reject(conn, :keys_unavailable) do
    Logger.error("authentication unavailable reason=keys_unavailable")
    error(conn, 503, "authentication_unavailable", "Tokens cannot be verified right now.")
  end

  def reject(conn, reason) do
    Logger.info("authentication rejected reason=#{reason}")

    conn
    |> put_resp_header("www-authenticate", "Bearer")
    |> error(401, "unauthorized", "A valid access token is required.")
  end

  @doc "Sends a JSON error and halts."
  @spec error(Plug.Conn.t(), pos_integer(), String.t(), String.t()) :: Plug.Conn.t()
  def error(conn, status, code, message) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(%{error: code, message: message}))
    |> halt()
  end
end
