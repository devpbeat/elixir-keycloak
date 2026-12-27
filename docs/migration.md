# Running the migration

The migration has three phases, and each can be undone until the last one.

| Phase | Setting | Who can sign in |
| --- | --- | --- |
| 1. Both logins | `LEGACY_LOGIN_ENABLED=true` | Everybody |
| 2. Legacy off | `LEGACY_LOGIN_ENABLED=false` | Linked users, through Keycloak |
| 3. Legacy code deleted | | The same, with no way back |

```mermaid
stateDiagram-v2
  state "1. Both logins" as both
  state "2. Legacy off" as off
  state "3. Legacy code deleted" as gone
  [*] --> both: deploy with LEGACY_LOGIN_ENABLED=true
  both --> off: unlinked_users is 0 and no legacy use
  off --> both: something was missed, set it back to true
  off --> gone: no need to go back
  gone --> [*]
  note right of both
    Legacy and Keycloak tokens accepted
    Users link their accounts
  end note
  note right of off
    /api/login and /api/account/link: 410
    Legacy tokens: 401
  end note
```

## Phase 1: link the accounts

Existing clients need no changes. Each user gets a Keycloak account and links it once, giving the
legacy password. With the demo's Bob, whose emails differ:

```sh
KC=http://localhost:8080/realms/migration/protocol/openid-connect/token
BOB=$(curl -s $KC -d grant_type=password -d client_id=demo-cli \
  -d username=bob -d password=demo-password | jq -r .access_token)

# On a new installation: 403 account_not_linked
curl -s localhost:4000/api/me -H "Authorization: Bearer $BOB"

curl -s localhost:4000/api/account/link -H "Authorization: Bearer $BOB" \
  -H 'Content-Type: application/json' \
  -d '{"email":"bob@example.test","password":"demo-password"}'

# Now: 200, with Bob's legacy account
curl -s localhost:4000/api/me -H "Authorization: Bearer $BOB"
```

If you create the Keycloak accounts yourself with a script, you can store each new account's id in
`users.keycloak_sub` directly. That is safe only because the script creates the account. Never fill
it in by matching emails with accounts that people registered on their own.

## Is it safe to turn it off?

```sh
ALICE_TOKEN=$(curl -s $KC -d grant_type=password -d client_id=demo-cli \
  -d username=alice -d password=demo-password | jq -r .access_token)
curl -s localhost:4000/api/admin/auth-usage -H "Authorization: Bearer $ALICE_TOKEN"
```

```json
{"unlinked_users": 1, "since_start": {"keycloak": 12, "legacy": 3, "legacy_login": 2}}
```

- [ ] `unlinked_users` is 0, or you know who is left and have decided what to do about them
- [ ] There have been no `authenticated method=legacy` lines in the logs for longer than your least
      frequent client takes to connect
- [ ] The clients that use `GET /api/reports` already sign in with Keycloak

The counters are per node and reset on restart, and the logger drops lines in bursts. For exact
numbers, export the `[:service_a, :auth]` telemetry event. Use the logs to see who is left.

## Phase 2: turn it off

Set `LEGACY_LOGIN_ENABLED=false` in `.env` and run `docker compose up -d`. Login and linking answer
410, and legacy tokens already issued get 401 at once. To go back, set it to `true` again: tokens
that have not expired work again.

Users without a link lose access, and can no longer link by themselves.

## Phase 3: delete it

Delete `ServiceA.LegacyLogin`, its controller, the link endpoint and `LEGACY_JWT_SECRET`, and drop
`users.password_hash`. The compiler points out what is left.

## Settings

| Variable | Used by | Meaning |
| --- | --- | --- |
| `LEGACY_LOGIN_ENABLED` | A | `true` or `false`. Any other value stops the start |
| `LEGACY_JWT_SECRET` | A | Signs legacy tokens, at least 32 bytes |
| `SERVICE_A_CLIENT_SECRET` | A, Keycloak | A's credential for the exchange |
| `KEYCLOAK_ISSUER` | A, B | Exact `iss` expected in tokens. Set in `docker-compose.yml` |
| `KEYCLOAK_INTERNAL_URL` | A, B | Address used to connect. Set in `docker-compose.yml` |
| `KEYCLOAK_ADMIN_PASSWORD`, `*_DB_PASSWORD`, `DEMO_USER_PASSWORD` | Compose | Demo credentials |

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| 401 and `reason=unknown_issuer` in the log | `KEYCLOAK_ISSUER` differs from the token's `iss`, or it is a legacy token with that login off |
| 401 and `reason=wrong_audience` | The client is missing the `service-a-access` scope |
| 503 `authentication_unavailable` | The service cannot reach `KEYCLOAK_INTERNAL_URL` |
| 403 on `/api/reports` with a Keycloak token | The user has no `reports:read` role in `service-b` |
| 502 `token_exchange_failed` with `error="unauthorized_client"` in the log | `SERVICE_A_CLIENT_SECRET` changed after the realm was imported |
| Changes to the realm file have no effect | The import skips an existing realm. See [Keycloak setup](keycloak.md#changing-the-realm) |
