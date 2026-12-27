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
flowchart TB
  subgraph users[Users]
    AL["alice<br/>role reports:read"]
    BO["bob<br/>no role"]
  end
  subgraph cli["demo-cli"]
    S1["scope basic: sub"]
    S2["scope service-a-access:<br/>audience mapper"]
    S3["scope roles: adds nothing,<br/>no role is available here"]
  end
  subgraph sa["service-a"]
    S4["scope basic: sub"]
    S5["scope service-b-access:<br/>allows the role reports:read"]
    S6["scope roles: writes the role<br/>and the audience"]
  end
  subgraph sb["service-b"]
    R["role reports:read"]
  end
  AL -->|password grant| cli
  BO -->|password grant| cli
  cli --> T1["Original token<br/>aud: service-a<br/>azp: demo-cli<br/>no roles"]
  T1 -->|"presented by service-a"| sa
  R -.->|"granted to alice"| AL
  R -.->|"mapped to the scope"| S5
  sa -->|"alice: role and scope match"| T2["Exchanged token<br/>aud: service-b<br/>azp: service-a<br/>roles: reports:read"]
  sa -->|"bob: no role"| E["400 Requested audience<br/>not available"]
```

## How Keycloak decides on an exchange

```mermaid
flowchart TD
  Q["POST token endpoint<br/>grant_type = token-exchange"] --> C{"Client credentials valid?"}
  C -->|no| E1["unauthorized_client<br/>A answers 502"]
  C -->|yes| S{"standard.token.exchange.enabled<br/>on this client?"}
  S -->|no| E2["invalid_request<br/>A answers 502"]
  S -->|yes| V{"Subject token signed by this realm,<br/>not expired, session open?"}
  V -->|no| E3["invalid_request: Invalid token<br/>A answers 401"]
  V -->|yes| U{"Is service-a in the token's aud?"}
  U -->|no| E4["Refused<br/>A answers 502"]
  U -->|yes| X{"Does the requested audience exist?"}
  X -->|no| E6["invalid_client: Audience not found<br/>A answers 502"]
  X -->|yes| D{"User has a role in service-b, and<br/>service-a has a scope that allows it?"}
  D -->|no| E5["invalid_request:<br/>Requested audience not available<br/>A answers 403"]
  D -->|yes| OK["New access token, signed by Keycloak<br/>sub: unchanged<br/>aud: service-b<br/>azp: service-a<br/>exp: not after the original's"]
```

The diagram shows the conditions, not necessarily the order in which Keycloak evaluates them.
A 502 means a configuration problem, which the user cannot solve.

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
