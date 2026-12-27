defmodule TokenAuth do
  @moduledoc """
  Local validation of JWTs.

  The unverified `iss` is used for one thing only: choosing the policy. That policy
  then dictates the key, the algorithms and the claims. If it rejects the token, the
  token is rejected; no other policy is tried.
  """

  alias TokenAuth.{JwksCache, Policy}

  @type reason ::
          :malformed
          | :unknown_issuer
          | :algorithm_not_allowed
          | :unknown_key
          | :keys_unavailable
          | :invalid_signature
          | :expired
          | :not_yet_valid
          | :wrong_audience
          | :wrong_token_type
          | :missing_subject

  @spec verify(String.t(), [Policy.t()]) :: {:ok, atom(), map()} | {:error, reason()}
  def verify(token, policies) do
    with {:ok, header, unverified} <- decode(token),
         {:ok, policy} <- choose_policy(unverified, policies),
         :ok <- check_algorithm(header, policy),
         {:ok, key} <- find_key(policy.keys, header),
         {:ok, claims} <- check_signature(token, key, policy),
         :ok <- check_times(claims, policy),
         :ok <- check_audience(claims, policy),
         :ok <- check_token_type(claims, policy),
         :ok <- check_subject(claims) do
      {:ok, policy.name, claims}
    end
  end

  defp decode(token) do
    with [header, payload, signature] <- String.split(token, "."),
         {:ok, %{} = header} <- decode_json(header),
         {:ok, %{} = payload} <- decode_json(payload),
         {:ok, _} <- Base.url_decode64(signature, padding: false) do
      {:ok, header, payload}
    else
      _ -> {:error, :malformed}
    end
  end

  defp decode_json(segment) do
    with {:ok, json} <- Base.url_decode64(segment, padding: false), do: JSON.decode(json)
  end

  defp choose_policy(%{"iss" => issuer}, policies) do
    case Enum.find(policies, &(&1.issuer == issuer)) do
      nil -> {:error, :unknown_issuer}
      policy -> {:ok, policy}
    end
  end

  defp choose_policy(_claims, _policies), do: {:error, :unknown_issuer}

  # The list comes from configuration. The token's `alg` can only be refused by it,
  # which rules out `none` and HS256 "signed" with the public key.
  defp check_algorithm(%{"alg" => alg}, policy) do
    if alg in policy.algorithms, do: :ok, else: {:error, :algorithm_not_allowed}
  end

  defp check_algorithm(_header, _policy), do: {:error, :algorithm_not_allowed}

  defp find_key({:secret, secret}, _header), do: {:ok, JOSE.JWK.from_oct(secret)}

  defp find_key({:jwks, cache}, %{"kid" => kid}) when is_binary(kid),
    do: JwksCache.fetch_key(cache, kid)

  defp find_key({:jwks, _cache}, _header), do: {:error, :unknown_key}

  # verify_strict applies the algorithm list again, inside the library.
  defp check_signature(token, key, policy) do
    case JOSE.JWT.verify_strict(key, policy.algorithms, token) do
      {true, %JOSE.JWT{fields: claims}, _jws} -> {:ok, claims}
      _ -> {:error, :invalid_signature}
    end
  end

  defp check_times(claims, policy) do
    now = System.system_time(:second)

    cond do
      not is_integer(claims["exp"]) -> {:error, :expired}
      claims["exp"] + policy.leeway <= now -> {:error, :expired}
      is_nil(claims["nbf"]) -> :ok
      not is_integer(claims["nbf"]) -> {:error, :not_yet_valid}
      claims["nbf"] - policy.leeway > now -> {:error, :not_yet_valid}
      true -> :ok
    end
  end

  defp check_audience(_claims, %{audience: :unchecked}), do: :ok

  # `aud` is a string or a list of strings (RFC 7519, section 4.1.3).
  defp check_audience(claims, policy) do
    if policy.audience in List.wrap(claims["aud"]), do: :ok, else: {:error, :wrong_audience}
  end

  defp check_token_type(_claims, %{token_type: :unchecked}), do: :ok
  defp check_token_type(%{"typ" => type}, %{token_type: type}), do: :ok
  defp check_token_type(_claims, _policy), do: {:error, :wrong_token_type}

  # Everything after this point identifies the user by `sub`.
  defp check_subject(%{"sub" => sub}) when is_binary(sub) and sub != "", do: :ok
  defp check_subject(_claims), do: {:error, :missing_subject}
end
