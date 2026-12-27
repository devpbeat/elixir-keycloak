defmodule ServiceA.Accounts do
  import Ecto.Query, only: [from: 2]

  alias ServiceA.Accounts.User
  alias ServiceA.Repo

  def get(id), do: Repo.get(User, id)

  def get_by_keycloak_sub(sub) when is_binary(sub), do: Repo.get_by(User, keycloak_sub: sub)

  @doc "Checks a legacy password. Takes the same time whether or not the email exists."
  def verify_password(email, password) do
    # Postgres rejects NUL characters, and bcrypt ignores whatever follows one.
    user = if not String.contains?(email <> password, <<0>>), do: Repo.get_by(User, email: email)

    cond do
      is_nil(user) ->
        Bcrypt.no_user_verify()
        {:error, :invalid_credentials}

      Bcrypt.verify_pass(password, user.password_hash) ->
        {:ok, user}

      true ->
        {:error, :invalid_credentials}
    end
  end

  @doc """
  Links a legacy account to a Keycloak account. An existing link is never replaced.

  The caller must have proved control of both accounts. A matching email proves nothing:
  anyone can register somebody else's address.
  """
  def link_keycloak(user_id, sub) do
    Repo.transact(fn ->
      # The lock makes two simultaneous requests for the same user run one after the other.
      user = Repo.one!(from u in User, where: u.id == ^user_id, lock: "FOR UPDATE")

      case user.keycloak_sub do
        nil -> store_link(user, sub)
        ^sub -> {:ok, user}
        _other -> {:error, :already_linked}
      end
    end)
  end

  def count_unlinked, do: Repo.aggregate(from(u in User, where: is_nil(u.keycloak_sub)), :count)

  defp store_link(user, sub) do
    user
    |> Ecto.Changeset.change(keycloak_sub: sub)
    |> Ecto.Changeset.unique_constraint(:keycloak_sub)
    |> Repo.update()
    |> case do
      {:ok, user} -> {:ok, user}
      {:error, _changeset} -> {:error, :already_linked}
    end
  end
end
