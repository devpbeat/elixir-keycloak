# Security

Each row is an attack or a failure, what stops it, and the test that proves it.

Tests are in [token_auth_test.exs](../apps/token_auth/test/token_auth_test.exs) (T),
[jwks_cache_test.exs](../apps/token_auth/test/jwks_cache_test.exs) (J),
[service_a_test.exs](../apps/service_a/test/service_a_test.exs) (A),
[service_b_test.exs](../apps/service_b/test/service_b_test.exs) (B) and
[migration_test.exs](../apps/integration/test/migration_test.exs) (I).

## Tokens

| Attack | Defence | Test |
| --- | --- | --- |
| `alg: none` | The algorithm list comes from configuration. `alg` can only be refused by it | T: rejects alg none |
| HS256 signed with the public key | Keycloak's policy only allows RS256 | T: rejects HS256 signed with the public key |
| Passing a token off as another issuer's | Each issuer has its own keys and algorithms, and no other policy is tried after a failure | T: never tries another issuer's key or algorithm |
| Using a token meant for another service | `aud` must contain this service | T: rejects invalid claims. I: only the new token opens B |
| Using an ID or refresh token as an access token | `typ` must be `Bearer` | I: ID tokens and refresh tokens are not access tokens |
| Changing the payload | The signature is checked before any claim is trusted | T: rejects a payload changed after signing |
| Malformed input to cause errors | Decoding returns errors instead of raising | T: rejects malformed input without raising |

`exp` and `nbf` allow 10 seconds of clock difference. A token without `exp` is rejected.

## Public keys

```mermaid
flowchart TD
  ST["Service starts"] --> F
  TI["Every 5 minutes"] --> F
  T["Token with a kid"] --> M{"kid in memory (ETS)?"}
  M -->|yes| OK["Verify the signature"]
  M -->|no| W{"Any attempt in the<br/>last 10 seconds?"}
  W -->|yes| Z{"Any keys in memory?"}
  W -->|no| F["GET the JWKS from Keycloak<br/>one at a time"]
  F -->|"error, timeout<br/>or no signing keys"| KEEP["Keep the previous keys<br/>and log an error"]
  F -->|200| P["Keep RSA and EC keys with use = sig<br/>skip malformed ones"]
  P --> REP["Replace the set:<br/>new keys in, withdrawn keys out"]
  REP --> G{"kid there now?"}
  KEEP --> G
  G -->|yes| OK
  G -->|no| Z
  Z -->|yes| X["401 unknown_key"]
  Z -->|no| Y["503 authentication_unavailable"]
```

The last question only applies when a token started the refresh.

| Situation | Behaviour | Test |
| --- | --- | --- |
| Keycloak rotates its keys | An unknown `kid` triggers a refresh | J: picks up a rotated key |
| Somebody sends made-up `kid` values | At most one refresh every 10 seconds, however many requests arrive | J: made-up kids do not flood the issuer |
| A key is withdrawn | The whole set is replaced every 5 minutes | J: withdrawn keys disappear |
| Keycloak is down | The known keys keep working | J: keeps the known keys |
| Keycloak publishes a malformed key | That key is skipped, the rest are used | J: skips a malformed key |
| Keycloak was never reachable | 503, because the failure is ours and not the caller's | J: reports that there are no keys at all |

The cost of the limit: if somebody is sending made-up `kid` values at the moment of a rotation,
tokens signed with the new key can be rejected for up to 10 seconds.

## Accounts

| Attack | Defence | Test |
| --- | --- | --- |
| Registering in Keycloak with a victim's email | Accounts are linked by `keycloak_sub`. The email in the token is never read | I: sharing an email does not give access |
| Linking a victim's account with a stolen legacy token | Linking needs the password | I: needs a Keycloak token |
| Replacing an existing link | Refused with 409, under a row lock and a unique index | I: an existing link is not replaced |
| Finding out which emails exist | Same answer for a wrong password and an unknown email, and a dummy hash to match the time | I: rejects a wrong password and an unknown email |

## The exchange

- Keycloak performs it. Service A never signs tokens for B and never forwards the original.
- Without a role in B, Keycloak refuses to issue the token. B checks the role again.
- `client_credentials` is not used, not even as a fallback for legacy users: B would see service A
  instead of the person.
- It does not cover delegation (`actor_token`, `act`), a separate Keycloak feature.

## Secrets and logs

- Rejections log a reason such as `wrong_audience`, never the token. Test B checks it.
- Parameters named like `password`, `token` or `secret` are filtered.
- After validation the `authorization` header is removed. The token needed for the exchange is kept
  inside a function, so printing the conn does not show it.
- The legacy signing secret must have at least 32 bytes, or the service does not start.

## Known limits

[Missing for production](../README.md#missing-for-production) lists what this demo leaves out,
starting with HTTPS and rate limiting on the password routes.
