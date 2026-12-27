# Architecture

Two Phoenix services share one validation library. Service A is the application being migrated:
it accepts both logins. Service B is a second API that only trusts Keycloak. Neither calls
Keycloak to validate a token; they use its public keys locally.

## Overview

```mermaid
flowchart LR
  N[New client] -->|1. sign in| K
  N -->|2. Keycloak token| A
  O[Legacy client] -->|email and password,<br/>then legacy token| A
  A[Service A] -->|3. exchange the token| K[Keycloak]
  A -->|4. new token| B[Service B]
  K -.->|public keys| A
  K -.->|public keys| B
  A --- DA[(users)]
  K --- DK[(Keycloak data)]
```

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
  R[Request with a bearer token] --> I{Unverified iss}
  I -->|Keycloak realm| K[Keycloak policy<br/>RS256, JWKS, aud, typ]
  I -->|legacy-app, if enabled| L[Legacy policy<br/>HS256, shared secret]
  I -->|anything else| X[401]
  K -->|invalid| X
  L -->|invalid| X
  K -->|sub| KU[Find user by keycloak_sub]
  L -->|sub| LU[Find user by id]
  KU -->|no link| N[403 account_not_linked]
  KU --> C[CurrentUser]
  LU --> C
  C --> H[Controller]
```

The unverified `iss` only selects a policy. The policy then fixes the key, the algorithms and the
claims, and a rejection is final.

Controllers read `conn.assigns.current_user` and nothing else. The one difference between
credentials, whether the token can be exchanged, is handled by the `ExchangeToken` plug.

## The token exchange

```mermaid
sequenceDiagram
  actor U as Client
  participant A as Service A
  participant K as Keycloak
  participant B as Service B
  U->>A: GET /api/reports (aud = service-a)
  A->>A: Validate locally, load user
  A->>K: Token exchange, audience = service-b<br/>authenticated as service-a
  K->>K: Has the user a role in B?<br/>May service-a request it?
  K-->>A: New token (same sub, aud = service-b, azp = service-a)
  A->>B: GET /api/reports with the new token
  B->>B: Validate locally, check reports:read
  B-->>A: Reports
  A-->>U: Reports
```

B still knows who the user is (`sub`) and which service is calling (`azp`). The user's own token
never leaves A except to go to Keycloak, and would not work in B.

## Linking an account

```mermaid
sequenceDiagram
  actor U as User
  participant K as Keycloak
  participant A as Service A
  U->>K: Sign in
  K-->>U: Access token
  U->>A: POST /api/account/link<br/>Keycloak token + legacy email and password
  A->>A: Verify the token, then the password
  A->>A: Lock the user row, store sub in keycloak_sub
  A-->>U: linked
```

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

## Design choices and their cost

| Choice | Why | Cost |
| --- | --- | --- |
| Validate locally instead of calling introspection | No Keycloak round trip per request, and it survives short outages | A closed session keeps working until the token expires, 5 minutes |
| Umbrella with a shared library | Security code exists once and is tested once | Both services upgrade it together |
| Permissions in A come from its database | Changing login cannot change what a user may do | They are not managed in Keycloak yet |
| Permissions in B come from Keycloak roles | B has no users of its own, and Keycloak can refuse the exchange itself | A role change needs a new token |
| JOSE directly, without a wrapper | Its `verify_strict` takes the algorithm list, which is the check that matters | Claims are checked in our own code, covered by tests |
| One exchange per request, no caching | Easier to follow, and access changes apply at once | One extra call to Keycloak per request to that route |
