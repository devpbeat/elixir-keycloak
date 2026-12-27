# API

Tokens go in `Authorization: Bearer <token>`. Errors have the form
`{"error": "code", "message": "text"}`.

## Service A, `localhost:4000`

| Route | Credential | Answer |
| --- | --- | --- |
| `POST /api/login` | Email and password | `{"token"}`, a legacy token valid for 1 hour |
| `GET /api/me` | Either | The current user |
| `GET /api/reports` | Keycloak only | B's reports, through the exchange |
| `POST /api/account/link` | Keycloak token, plus legacy email and password | `{"linked": true}` |
| `GET /api/admin/auth-usage` | Either, with the `admin` permission | Use of each login |
| `GET /health` | None | `{"status": "ok"}` |

## Service B, `localhost:4001`

| Route | Credential | Answer |
| --- | --- | --- |
| `GET /api/reports` | Keycloak token with audience `service-b` and role `reports:read` | The reports, `requested_by` and `through_client` |
| `GET /health` | None | `{"status": "ok"}` |

B is published only so that you can check that it rejects the user's original token.

## Errors

| Status | Code | When |
| --- | --- | --- |
| 400 | `bad_request` | Email or password missing |
| 401 | `unauthorized` | Token missing or invalid. The reason is only in the log |
| 401 | `invalid_credentials` | Wrong email or password |
| 403 | `forbidden` | Valid token without the permission or role |
| 403 | `account_not_linked` | Keycloak account without a local one |
| 403 | `keycloak_login_required` | Legacy token on a route that uses the exchange |
| 409 | `already_linked` | One of the two accounts already has another link |
| 410 | `legacy_login_disabled` | The legacy login is turned off |
| 502 | `token_exchange_failed` | The exchange failed for a reason other than access |
| 502 | `service_b_unavailable` | B did not answer correctly |
| 503 | `authentication_unavailable` | No public keys have ever been obtained |

## Demo users

The password is `DEMO_USER_PASSWORD` for all of them.

| Person | Legacy | Keycloak | Shows |
| --- | --- | --- | --- |
| Alice | `alice@example.test`, admin | `alice`, role in B | A linked account, and the full flow |
| Bob | `bob@example.test` | `bob`, no role in B | Linking with different emails, and a refused exchange |
| Carol | `carol@example.test` | None | A user who has not migrated |
| Mallory | None | `mallory`, with Carol's email | Why emails do not link accounts |
