defmodule ServiceA.Repo.Migrations.CreateUsers do
  use Ecto.Migration

  # The table as the legacy application had it.
  def change do
    create table(:users) do
      add :email, :text, null: false
      add :name, :text, null: false
      add :password_hash, :text, null: false
      add :permissions, {:array, :text}, null: false, default: []
    end

    create unique_index(:users, [:email])
  end
end
