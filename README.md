# elixir-keycloak

Migrating a Phoenix API from its own login to Keycloak without cutting off existing users.
Both logins work at the same time, and the legacy one can be turned off with a setting.

```
new client ────── Keycloak token ──┐
                                   ├─> service A ── exchanged token ──> service B
legacy client ─── legacy token ────┘       └── token exchange ──> Keycloak
```

| Path | Contents |
| --- | --- |
| `keycloak/migration-realm.json` | Realm: clients, scopes, roles and demo users |
| `apps/token_auth` | JWT validation and the public key (JWKS) cache, used by both services |
| `apps/service_a` | Accepts both logins, links accounts, exchanges tokens |
| `apps/service_b` | Accepts only Keycloak tokens issued for it |
| `apps/integration` | Tests against the running services |

## Documentation

| Document | Answers |
| --- | --- |
| [Architecture](docs/architecture.md) | How the pieces fit, with diagrams, and where to start reading |
| [Security](docs/security.md) | Which attacks are covered, how, and by which test |
| [Keycloak setup](docs/keycloak.md) | What the realm contains and how the exchange works |
| [Decisions](docs/decisions.md) | The debatable choices, their alternatives and their cost |
| [API](docs/api.md) | Routes, errors and demo users |
| [Running the migration](docs/migration.md) | Linking accounts, retiring the legacy login, troubleshooting |

The legacy login is a simple Phoenix one: a `users` table with bcrypt passwords, and
`POST /api/login`, which returns an HS256 JWT.

## Start

You need Docker, `jq` for the examples, and ports 8080, 4000 and 4001 free.

```sh
cp env.example .env
docker compose up -d --build --wait
```

The Keycloak console is at http://localhost:8080 (user `admin`, password in `.env`).

## Try it

```sh
KC=http://localhost:8080/realms/migration/protocol/openid-connect/token

# Alice signs in with Keycloak
TOKEN=$(curl -s $KC -d grant_type=password -d client_id=demo-cli \
  -d username=alice -d password=demo-password | jq -r .access_token)

# Service A accepts her token, exchanges it, and calls B with the new one: 200
curl -s localhost:4000/api/reports -H "Authorization: Bearer $TOKEN"

# Service B rejects the original token: 401
curl -s localhost:4001/api/reports -H "Authorization: Bearer $TOKEN"

# The legacy login resolves to the same user
LEGACY=$(curl -s localhost:4000/api/login -H 'Content-Type: application/json' \
  -d '{"email":"alice@example.test","password":"demo-password"}' | jq -r .token)
curl -s localhost:4000/api/me -H "Authorization: Bearer $LEGACY"
curl -s localhost:4000/api/me -H "Authorization: Bearer $TOKEN"

# Legacy tokens cannot be exchanged: 403 keycloak_login_required
curl -s localhost:4000/api/reports -H "Authorization: Bearer $LEGACY"
```

## Tests

```sh
mix deps.get && mix test                                 # fast: needs Elixir, not Docker
docker compose run --rm --build --no-deps tests mix test # the same, without installing Elixir
docker compose run --rm --build tests                    # integration, against the real Keycloak
```

## Decisions worth knowing

**One issuer, two addresses.** Browsers reach Keycloak at `localhost:8080` and containers at
`keycloak:8080`. `KC_HOSTNAME` is a full URL, so every token says
`iss=http://localhost:8080/realms/migration` whichever address was used. The services compare
`iss` with `KEYCLOAK_ISSUER` and connect through `KEYCLOAK_INTERNAL_URL`; they never derive one
from the other.

**Who may reach B.** The exchange's `audience` parameter only filters. B is available because the
user has the `reports:read` role in `service-b` and service A has the `service-b-access` scope.
Without the role, Keycloak refuses the exchange and A answers 403.

**Accounts are linked by `users.keycloak_sub`, never by email.** `POST /api/account/link` needs a
Keycloak token and the legacy password, which proves control of both accounts. A Keycloak user
without a link gets 403 `account_not_linked`. In the demo, `mallory` signed up in Keycloak with
Carol's email and gets nowhere.

**Permissions in A come from its database**, so they do not depend on which login was used.

## Retiring the legacy login

1. Give each user a Keycloak account and have them link it while the legacy login still works.
2. Watch `GET /api/admin/auth-usage` (needs the `admin` permission; Alice has it) until
   `unlinked_users` is 0 and `legacy_login` and `legacy` stop growing. Those counters are per
   node and reset on restart. The `authenticated method=legacy` log lines
   show which users are left, but the logger drops lines in bursts: to count, export the
   `[:service_a, :auth]` telemetry event.
3. Set `LEGACY_LOGIN_ENABLED=false` in `.env` and run `docker compose up -d`. Login answers 410,
   and legacy tokens already issued stop working at once. Setting it back to `true` undoes it.
4. Later, delete `ServiceA.LegacyLogin`, the link endpoint and the `password_hash` column.

## Missing for production

- HTTPS everywhere, real secrets from a secret manager, and Keycloak in high availability.
- The authorization code flow with PKCE for real clients. `demo-cli` uses the password grant only
  so that `curl` can sign in; delete it, along with the demo users.
- Rate limiting on `/api/login` and `/api/account/link`, which both check passwords.
- Creating local accounts for people who only ever had a Keycloak one.
- Immediate revocation. Validation is local, so a closed Keycloak session keeps working in A and
  B until its token expires (5 minutes). Only the exchange notices sooner.
- If your real legacy tokens have no `iss`, `TokenAuth` needs an explicit rule for them.
