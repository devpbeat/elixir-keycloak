# Keycloak setup

The whole configuration is [migration-realm.json](../keycloak/migration-realm.json), imported on the
first start. Nothing is configured by hand in the console.

## Terms

| Term | Meaning here |
| --- | --- |
| Realm | An isolated set of users, clients and keys: `migration` |
| Client | An application known to Keycloak. Services are clients too |
| Client role | A permission that belongs to a client: `reports:read` in `service-b` |
| Client scope | A reusable set of claims and roles that a client can be given |
| Mapper | A rule that writes a claim into the token |

## Clients

| Client | Type | Purpose |
| --- | --- | --- |
| `demo-cli` | Public, password grant | Lets `curl` and the tests sign in. Not for production |
| `service-a` | Confidential, **standard token exchange enabled** | Requests the exchange. No login flow of its own |
| `service-b` | Confidential, all flows disabled | Only an audience and the owner of `reports:read` |

All of them have `fullScopeAllowed: false`. Otherwise every token would carry all the user's roles,
and with them B's audience, and the user's original token would open service B.

## How each audience gets into the token

| Token | `aud` | Because |
| --- | --- | --- |
| Alice's, from `demo-cli` | `service-a` | The `service-a-access` scope has an audience mapper |
| After the exchange | `service-b` | The user has `reports:read`, and the `service-b-access` scope lets `service-a` obtain it |

The difference is intentional. Anyone who signs in may talk to A, while B needs a role. The
`audience resolve` mapper turns that role into the audience.

```mermaid
flowchart LR
  subgraph T1[Token from demo-cli]
    S1[Scope service-a-access] -->|audience mapper| A1[aud: service-a]
  end
  subgraph T2[Token after the exchange]
    R[User has the role reports:read] --> BOTH{Both?}
    S2[Client service-a has the scope<br/>service-b-access] --> BOTH
    BOTH -->|yes| A2[aud: service-b<br/>role: reports:read]
    BOTH -->|no| E[Exchange refused]
  end
  A1 -->|service-a may present it| T2
```

## How Keycloak decides on an exchange

```mermaid
flowchart TD
  Q[Exchange request] --> C{Valid client credentials?}
  C -->|no| E1[unauthorized_client]
  C -->|yes| S{Exchange enabled<br/>on this client?}
  S -->|no| E2[invalid_request]
  S -->|yes| V{Subject token valid<br/>and session open?}
  V -->|no| E3[invalid_request:<br/>Invalid token]
  V -->|yes| U{Is this client in<br/>the token's aud?}
  U -->|no| E4[Refused]
  U -->|yes| D{Is service-b available<br/>for this user and client?}
  D -->|no| E5[invalid_request:<br/>Requested audience not available]
  D -->|yes| OK[New token:<br/>same sub, aud service-b]
```

The diagram shows the conditions, not necessarily the order in which Keycloak evaluates them.
Service A turns the third refusal into 401, the last one into 403 and the rest into 502.

## The exchange with curl

With the project running and the demo values of `env.example`:

```sh
KC=http://localhost:8080/realms/migration/protocol/openid-connect/token

TOKEN=$(curl -s $KC -d grant_type=password -d client_id=demo-cli \
  -d username=alice -d password=demo-password | jq -r .access_token)

curl -s $KC -u service-a:demo-service-a-secret-change-me \
  -d grant_type=urn:ietf:params:oauth:grant-type:token-exchange \
  -d subject_token_type=urn:ietf:params:oauth:token-type:access_token \
  -d subject_token=$TOKEN \
  -d audience=service-b | jq -r .access_token | jq -R 'split(".")[1] | @base64d | fromjson'
```

The result, shortened:

```json
{
  "iss": "http://localhost:8080/realms/migration",
  "aud": "service-b",
  "sub": "a11ce000-0000-4000-8000-000000000001",
  "typ": "Bearer",
  "azp": "service-a",
  "resource_access": { "service-b": { "roles": ["reports:read"] } }
}
```

With `username=bob`, who has no role in B, Keycloak answers
`Requested audience not available: service-b`.

## Rules of the standard exchange (V2)

- The switch is on the client that makes the request, which must be confidential. In the realm file
  it is the attribute `standard.token.exchange.enabled`.
- That client must be in the `aud` of the token it presents.
- `audience` filters what is already available. It never adds anything.
- The new token expires no later than the original.

Many examples online describe V1, which is deprecated and works differently. Reference:
[Keycloak token exchange](https://www.keycloak.org/securing-apps/token-exchange).

## The issuer

`KC_HOSTNAME=http://localhost:8080` is a full URL, so it fixes the `iss` of every token. Without it,
Keycloak would derive the issuer from each request, and tokens obtained through `localhost:8080` and
`keycloak:8080` would have different ones.

The services do not use discovery. They have the expected issuer and the internal address as two
separate settings.

## Changing the realm

The import skips a realm that already exists. To apply changes to the file, recreate the database.
**This deletes all users and links of the demo:**

```sh
docker compose down -v
docker compose up -d --wait
```
