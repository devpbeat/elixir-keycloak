defmodule ServiceA.Accounts.User do
  use Ecto.Schema

  schema "users" do
    field :email, :string
    field :name, :string
    field :password_hash, :string, redact: true
    field :permissions, {:array, :string}, default: []
    field :keycloak_sub, :string
  end
end
