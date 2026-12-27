# Decisions

The three most debatable decisions come first, with the alternatives and when each would be better.

## 1. Tokens are validated locally, without asking Keycloak

**Chosen:** each service checks the signature and the claims with Keycloak's public keys, cached in
memory.

| Alternative | Gains | Costs |
| --- | --- | --- |
| Introspection on every request | A closed session stops working at once | One call to Keycloak per request, and when Keycloak is down, so is every API |
| Validation in an API gateway | One place to maintain | Services trust the network: whoever gets past the gateway is not checked |

**What it costs here:** after a logout, the token keeps working until it expires, at most 5 minutes.
The exchange does notice, because Keycloak checks the session.

**When to change it:** if an operation cannot tolerate those 5 minutes, such as a payment, use
introspection on that route only.

## 2. Service A takes permissions from its database, not from the token

**Chosen:** Keycloak says who the user is. The `users` table says what they may do in service A, with
either login.

| Alternative | Gains | Costs |
| --- | --- | --- |
| Keycloak roles for Keycloak users, database for legacy users | Closer to the final state | The same person could have different permissions depending on how they signed in |
| Move all permissions to Keycloak first | One source for every service | Legacy tokens carry no roles, so they would have to be looked up in Keycloak, and two migrations happen at once |

**What it costs here:** two models live side by side, because service B does use Keycloak roles. It
has no users table, and the role is what lets Keycloak refuse the exchange.

**When to change it:** once the legacy login is off, moving A's permissions to Keycloak is a separate
and simpler step.

## 3. Linking an account needs the legacy password

**Chosen:** the user presents a Keycloak token and the legacy password. The link stores the Keycloak
`sub` and is never replaced.

| Alternative | Gains | Costs |
| --- | --- | --- |
| Link when the emails match | No effort for the user | Whoever registers somebody else's email in Keycloak takes over their account |
| Match only verified emails | Little effort, and much safer | Depends on every Keycloak identity source verifying emails, and on addresses never being reassigned |
| Accept a legacy token as proof | The user does not type the password again | A stolen token, valid for an hour, becomes permanent access |
| Create the Keycloak accounts with a script and store their ids | Nobody has to link anything | Users need a way to set a new password, unless Keycloak is extended to read bcrypt |

**What it costs here:** each user has to do something, and some will not.

**When to change it:** for a large user base, combine it with the script. Both fill the same column,
so the rest of the code does not change.

## Smaller decisions

| Decision | Why | Cost |
| --- | --- | --- |
| Umbrella with a shared `token_auth` library | Security code exists and is tested once | Both services upgrade it together |
| JOSE without a wrapper | `verify_strict` takes the algorithm list, the check that matters most | Claims are checked in our code, covered by tests |
| One exchange per request, without caching | Access changes apply at once | One extra call to Keycloak on that route |
| B's audience depends on a role | Keycloak refuses the exchange before B is called | Granting access requires assigning a role |
| 403, not 401, for legacy users on the exchange route | Their credential is valid; signing in again the same way would not help | Clients must handle `keycloak_login_required` |
| 503 when no public keys were ever loaded | The failure is ours, and a 401 would make clients discard good tokens | One more status to handle |
