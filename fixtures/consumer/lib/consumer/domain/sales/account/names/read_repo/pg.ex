defmodule Consumer.Domain.Sales.Account.Names.ReadRepo.Pg do
  @moduledoc "Реализация узкого read-репозитория подписей поверх write-репозитория счёта."

  @behaviour Consumer.Domain.Sales.Account.Names.ReadRepo

  alias Consumer.Domain.Sales.Account
  alias Consumer.Domain.Sales.Account.Names.View
  alias Core.Context
  alias Core.Prim
  alias Core.Repo
  alias Core.Result

  require Core.Config

  @repo Core.Config.repo!(Account.Repo)

  @impl true
  @spec get_many([{Account.ID.t(), Core.Version.expected()}], Context.t(), Repo.opts()) :: Result.t([View.t()])

  def get_many(pairs, context, opts \\ [])

  def get_many([], %Context{}, _opts), do: {:ok, []}

  def get_many(pairs, %Context{} = context, _opts) when is_list(pairs) do
    with {:ok, accounts} <- @repo.get_many(pairs, context) do
      existing = Enum.reject(accounts, &is_nil(&1.version))
      {:ok, Enum.map(existing, &view/1)}
    end
  end

  # ---

  defp view(%Account{} = account) do
    %View{id: Prim.unwrap(account.id), name: name(account.name)}
  end

  defp name(nil), do: nil
  defp name(%Account.Name{} = name), do: Prim.unwrap(name)
end
