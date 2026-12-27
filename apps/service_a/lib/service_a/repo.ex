defmodule ServiceA.Repo do
  use Ecto.Repo, otp_app: :service_a, adapter: Ecto.Adapters.Postgres
end
