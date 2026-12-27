defmodule TokenAuth.Policy do
  @moduledoc """
  What a service accepts from one issuer.

  Each issuer has its own keys and its own algorithms, so a token can never be
  checked with another issuer's key.

    * `:keys` - `{:jwks, cache}` for public keys, or `{:secret, binary}` for HMAC.
    * `:audience` - the required `aud`, or `:unchecked` for issuers that do not set one.
    * `:token_type` - the required `typ` claim, or `:unchecked`. Keycloak marks access
      tokens as `Bearer`, ID tokens as `ID` and refresh tokens as `Refresh`.
    * `:leeway` - clock tolerance in seconds for `exp` and `nbf`.
  """

  @enforce_keys [:name, :issuer, :algorithms, :keys, :audience, :token_type]
  # The HMAC secret must not show up in logs or crash reports.
  @derive {Inspect, except: [:keys]}
  defstruct @enforce_keys ++ [leeway: 10]

  @type t :: %__MODULE__{
          name: atom(),
          issuer: String.t(),
          algorithms: [String.t()],
          keys: {:jwks, atom()} | {:secret, binary()},
          audience: String.t() | :unchecked,
          token_type: String.t() | :unchecked,
          leeway: non_neg_integer()
        }
end
