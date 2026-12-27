defmodule ServiceA.Repo.Migrations.AddKeycloakSubToUsers do
  use Ecto.Migration

  # The explicit link between both accounts. Null means "not linked yet". The unique index
  # prevents one Keycloak account from opening two legacy accounts.
  def change do
    alter table(:users) do
      add :keycloak_sub, :text
    end

    create unique_index(:users, [:keycloak_sub])
  end
end
