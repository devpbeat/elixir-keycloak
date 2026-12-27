# Architecture

Two Phoenix services share one validation library. Service A is the application being migrated:
it accepts both logins. Service B is a second API that only trusts Keycloak. Neither calls
Keycloak to validate a token; they use its public keys locally.

## Overview

```mermaid
flowchart TB
  subgraph clients[Clients]
    N[New client]
    O[Legacy client]
  end
  subgraph compose[Docker Compose network]
    A["Service A :4000<br/>Phoenix, both logins"]
    B["Service B :4001<br/>Phoenix, Keycloak only"]
    K["Keycloak 26.8.4 :8080<br/>realm: migration"]
    DA[("Postgres<br/>users, keycloak_sub")]
    DK[("Postgres<br/>realm, sessions, keys")]
  end
  N <-->|"1. sign in, get a token<br/>aud: service-a"| K
  N -->|"2. request with the<br/>Keycloak token"| A
  O -->|"POST /api/login, then requests<br/>with the HS256 token"| A
  A <-->|"3. exchange it for a token<br/>aud: service-b"| K
  A -->|"4. request with<br/>the new token"| B
  B -.->|"public keys (JWKS)"| K
  A --- DA
  K --- DK
```

Service A also reads the public keys, under the same rules as B: at start, every 5 minutes, and when
an unknown key appears.

Keycloak has three jobs: it signs users in, it publishes the keys that let the services check its
tokens, and it decides whether service A may obtain a token for service B.

## Components

| Component | Responsibility | State |
| --- | --- | --- |
| Keycloak | Signs users in, issues tokens, performs the exchange | Its own Postgres |
| `service_a` | Both logins, account linking, exchange, calls to B | Postgres, `users` table |
| `service_b` | Reports, authorized by Keycloak roles | None |
| `token_auth` | `TokenAuth.verify/2`, JWKS cache, HTTP error helpers | Keys in memory |

The services are separate releases in one umbrella. They share code, but each is configured with
its own audience and validates on its own.

## A request with either login

```mermaid
flowchart TD
  R["Request to service A"] --> H{"Authorization: Bearer?"}
  H -->|no| X1["401 missing_token"]
  H -->|yes| D{"Three segments,<br/>valid Base64 and JSON?"}
  D -->|no| X2["401 malformed"]
  D -->|yes| I{"Unverified iss"}
  I -->|"unknown, or legacy turned off"| X3["401 unknown_issuer"]

  I -->|"http://localhost:8080/realms/migration"| KA{"alg is RS256?"}
  KA -->|no| X4["401 algorithm_not_allowed"]
  KA -->|yes| KK{"kid in the JWKS cache?"}
  KK -->|"no, after a refresh"| X5["401 unknown_key"]
  KK -->|"no keys were ever loaded"| X6["503 authentication_unavailable"]
  KK -->|yes| KS{"RSA signature valid?"}
  KS -->|no| X7["401 invalid_signature"]
  KS -->|yes| KC{"exp and nbf, aud = service-a,<br/>typ = Bearer, sub present?"}
  KC -->|no| X8["401 expired, not_yet_valid, wrong_audience,<br/>wrong_token_type or missing_subject"]
  KC -->|yes| KU{"users.keycloak_sub = sub?"}
  KU -->|no| X9["403 account_not_linked"]

  I -->|"legacy-app"| LA{"alg is HS256?"}
  LA -->|no| X4
  LA -->|yes| LS{"HMAC valid with<br/>LEGACY_JWT_SECRET?"}
  LS -->|no| X7
  LS -->|yes| LC{"exp and nbf valid,<br/>sub present?"}
  LC -->|no| X8
  LC -->|yes| LU{"users.id = sub?"}
  LU -->|no| X10["401 unknown_user"]

  KU -->|yes| M["Count the use: counter, telemetry, log"]
  LU -->|yes| M
  M --> C["CurrentUser<br/>id, email, name, permissions"]
  C --> P{"Route needs a permission?"}
  P -->|"yes, and it is missing"| X11["403 forbidden"]
  P -->|"no, or granted"| T["Controller"]
```

The 401 boxes show the reason written to the log. The client always gets the same `unauthorized`, so
it cannot use the answers to improve a forged token.

The unverified `iss` only selects a policy. The policy then fixes the key, the algorithms and the
claims, and a rejection is final.

Controllers read `conn.assigns.current_user` and nothing else. The one difference between
credentials, whether the token can be exchanged, is handled by the `ExchangeToken` plug.

## The token exchange

```mermaid
sequenceDiagram
  autonumber
  actor U as Client
  participant A as Service A
  participant K as Keycloak
  participant B as Service B
  U->>A: GET /api/reports<br/>Bearer token: aud = service-a, azp = demo-cli
  A->>A: Validate locally, find the user by keycloak_sub
  alt Legacy token
    A-->>U: 403 keycloak_login_required
  else Keycloak token
    A->>K: POST /protocol/openid-connect/token<br/>Basic auth: service-a and its secret<br/>grant_type = ...:token-exchange<br/>subject_token = the user's token<br/>audience = service-b
    K->>K: Client credentials, exchange enabled?
    K->>K: Subject token valid, session open, aud includes service-a?
    K->>K: User has reports:read, service-a has service-b-access?
    alt User has no role in service-b
      K-->>A: 400 Requested audience not available
      A-->>U: 403 forbidden
    else Session closed or token expired
      K-->>A: 400 Invalid token
      A-->>U: 401 unauthorized
    else Any other failure
      K-->>A: Error, or no answer
      A-->>U: 502 token_exchange_failed
    else Allowed
      K-->>A: New token: same sub, aud = service-b,<br/>azp = service-a, roles = reports:read
      A->>B: GET /api/reports with the new token
      B->>B: Validate locally: RS256, JWKS, iss, exp, nbf,<br/>aud = service-b, typ = Bearer
      alt Valid, with the role
        B-->>A: 200 reports, requested_by = sub
        A-->>U: 200 reports
      else Valid, without the role
        B-->>A: 403
        A-->>U: 403 forbidden
      else Anything else
        B-->>A: 401 or 5xx, or no answer
        A-->>U: 502 service_b_unavailable
      end
    end
  end
```

B still knows who the user is (`sub`) and which service is calling (`azp`). The user's own token
never leaves A except to go to Keycloak, and would not work in B.

## Linking an account

```mermaid
sequenceDiagram
  autonumber
  actor U as User
  participant K as Keycloak
  participant A as Service A
  participant D as users table
  U->>K: Sign in
  K-->>U: Access token, sub = Keycloak account id
  U->>A: POST /api/account/link<br/>Bearer Keycloak token<br/>body: legacy email and password
  alt Legacy login turned off
    A-->>U: 410 legacy_login_disabled
  else Turned on
    A->>A: Validate the Keycloak token
    Note over A: Not valid: 401 unauthorized
    A->>D: Find the user by legacy email
    A->>A: Check the password with bcrypt
    Note over A: Wrong password or unknown email: 401 invalid_credentials
    A->>D: BEGIN, SELECT ... FOR UPDATE
    alt keycloak_sub is null
      A->>D: UPDATE keycloak_sub = sub
      Note over D: Unique index: a sub used by<br/>another user is refused with 409
      A-->>U: 200 linked
    else Same sub already stored
      A-->>U: 200 linked, nothing changes
    else Another sub stored
      A-->>U: 409 already_linked
    end
  end
```

## The link in the database

```mermaid
erDiagram
  KEYCLOAK_USER |o--o| USERS : "sub = keycloak_sub"
  KEYCLOAK_USER {
    uuid id "becomes the sub claim"
    text username
    text email "never used to link"
  }
  USERS {
    bigint id PK "sub of legacy tokens"
    text email UK "legacy login"
    text name
    text password_hash "bcrypt"
    text_array permissions "for both logins"
    text keycloak_sub UK "null until linked"
  }
```

## A request, step by step

`GET /api/reports` with a Keycloak token, from the login to service B:

| Step | Where |
| --- | --- |
| 1. Alice signs in and Keycloak issues a token with `aud: service-a` | `demo-cli` in [migration-realm.json](../keycloak/migration-realm.json) |
| 2. The route runs two plugs, `Authenticate` and `ExchangeToken` | [router.ex](../apps/service_a/lib/service_a/router.ex) |
| 3. The token is read from the header | `bearer_token/1` in [http.ex](../apps/token_auth/lib/token_auth/http.ex) |
| 4. The issuer selects the policy, and the token is validated | `verify/2` in [token_auth.ex](../apps/token_auth/lib/token_auth.ex) |
| 5. The public key comes from memory | `fetch_key/2` in [jwks_cache.ex](../apps/token_auth/lib/token_auth/jwks_cache.ex) |
| 6. `sub` becomes a `CurrentUser` | `authenticate/1` in [auth.ex](../apps/service_a/lib/service_a/auth.ex) |
| 7. Keycloak exchanges the token | `exchange/2` in [token_exchange.ex](../apps/service_a/lib/service_a/token_exchange.ex) |
| 8. A calls B with the new token | `reports/1` in [service_b_client.ex](../apps/service_a/lib/service_a/service_b_client.ex) |
| 9. B validates it and checks the role | `authenticate/2` and `require_role/2` in [auth.ex](../apps/service_b/lib/service_b/auth.ex) |

## Where to start reading

| To understand | Read |
| --- | --- |
| How a token is validated | [token_auth.ex](../apps/token_auth/lib/token_auth.ex) |
| Key caching and rotation | [jwks_cache.ex](../apps/token_auth/lib/token_auth/jwks_cache.ex) |
| How both logins meet | [auth.ex](../apps/service_a/lib/service_a/auth.ex) |
| The exchange request | [token_exchange.ex](../apps/service_a/lib/service_a/token_exchange.ex) |
| What legacy users get on that route | [exchange_token.ex](../apps/service_a/lib/service_a/plugs/exchange_token.ex) |
| Account linking | [accounts.ex](../apps/service_a/lib/service_a/accounts.ex) |
| The behaviour, end to end | [migration_test.exs](../apps/integration/test/migration_test.exs) |

The reasons behind the design are in [Decisions](decisions.md).
