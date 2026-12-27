import Config

# Each release reads only its own variables. A missing one stops the start.
if config_env() == :prod do
  keycloak_realm_url = System.fetch_env!("KEYCLOAK_INTERNAL_URL") <> "/realms/migration"

  keycloak = [
    # What tokens say in `iss`. It is compared, never used to connect.
    issuer: System.fetch_env!("KEYCLOAK_ISSUER"),
    # Where the containers connect.
    jwks_url: keycloak_realm_url <> "/protocol/openid-connect/certs"
  ]

  http = [ip: {0, 0, 0, 0}, port: String.to_integer(System.fetch_env!("PORT"))]

  case System.fetch_env!("RELEASE_NAME") do
    "service_a" ->
      legacy_enabled =
        case System.fetch_env!("LEGACY_LOGIN_ENABLED") do
          "true" -> true
          "false" -> false
          _ -> raise ~s(LEGACY_LOGIN_ENABLED must be "true" or "false")
        end

      legacy_secret = if legacy_enabled, do: System.fetch_env!("LEGACY_JWT_SECRET")

      if legacy_enabled and byte_size(legacy_secret) < 32,
        do: raise("LEGACY_JWT_SECRET must have at least 32 bytes")

      config :service_a, ServiceA.Endpoint, http: http, server: true

      config :service_a, ServiceA.Repo,
        hostname: System.fetch_env!("DB_HOST"),
        database: System.fetch_env!("DB_NAME"),
        username: System.fetch_env!("DB_USER"),
        password: System.fetch_env!("DB_PASSWORD")

      config :service_a, :legacy_login, enabled: legacy_enabled, jwt_secret: legacy_secret

      config :service_a,
             :keycloak,
             keycloak ++
               [
                 token_url: keycloak_realm_url <> "/protocol/openid-connect/token",
                 client_id: "service-a",
                 client_secret: System.fetch_env!("SERVICE_A_CLIENT_SECRET")
               ]

      config :service_a, service_b_url: System.fetch_env!("SERVICE_B_URL")

    "service_b" ->
      config :service_b, ServiceB.Endpoint, http: http, server: true
      config :service_b, :keycloak, keycloak
  end
end
