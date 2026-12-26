defmodule Consumer.Domain.Sales.Account.Resolver do
  @moduledoc "Резолвер подписей счёта: тонкий фасад над экспортированным `Names.ReadRepo`."

  @behaviour Core.Labels.Resolver

  alias Consumer.Domain.Sales.Account
  alias Consumer.Domain.Sales.Account.Names.ReadRepo
  alias Core.Context
  alias Core.Labels.Refs
  alias Core.Prim
  alias Core.Result

  require Core.Config

  @read_repo Core.Config.repo!(ReadRepo)

  @impl true
  @spec get_names([struct()], Context.t()) :: Result.t(Refs.t())

  def get_names(ids, %Context{} = context) when is_list(ids) do
    account_ids = for %Account.ID{} = id <- ids, do: id
    pairs = for id <- account_ids, do: {id, :current}

    with {:ok, views} <- @read_repo.get_many(pairs, context) do
      names = Map.new(views, &{&1.id, &1.name})

      case Enum.find(account_ids, &(not Map.has_key?(names, Prim.unwrap(&1)))) do
        nil ->
          {:ok, Map.new(ids, &{&1, lookup(&1, names)})}

        missing ->
          {:error, Account.Errors.domain(Account, :not_found, %{id: Prim.unwrap(missing)})}
      end
    end
  end

  # ---

  defp lookup(%Account.ID{} = id, names), do: Map.get(names, Prim.unwrap(id))
  defp lookup(%_{}, _names), do: nil
end
