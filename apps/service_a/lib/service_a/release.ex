defmodule ServiceA.Release do
  @moduledoc "Runs before the service starts: migrations and demo users."

  alias ServiceA.Accounts.User
  alias ServiceA.Repo

  # Alice's id in keycloak/migration-realm.json. Hers is the only account linked from the
  # start. Bob has to link his. Carol has no Keycloak account, but Keycloak's mallory was
  # registered with her email.
  @alice_sub "a11ce000-0000-4000-8000-000000000001"

  def setup do
    {:ok, _} = Application.ensure_all_started(:bcrypt_elixir)

    {:ok, _, _} =
      Ecto.Migrator.with_repo(ServiceA.Repo, fn repo ->
        Ecto.Migrator.run(repo, :up, all: true)
        seed(System.fetch_env!("DEMO_USER_PASSWORD"))
      end)
  end

  defp seed(password) do
    users = [
      %{
        email: "alice@example.test",
        name: "Alice",
        permissions: ["admin"],
        keycloak_sub: @alice_sub
      },
      %{email: "bob@example.test", name: "Bob", permissions: [], keycloak_sub: nil},
      %{email: "carol@example.test", name: "Carol", permissions: [], keycloak_sub: nil}
    ]

    rows = Enum.map(users, &Map.put(&1, :password_hash, Bcrypt.hash_pwd_salt(password)))
    Repo.insert_all(User, rows, on_conflict: :nothing, conflict_target: :email)
  end
end
