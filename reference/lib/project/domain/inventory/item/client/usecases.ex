defmodule Project.Domain.Inventory.Item.Client.Usecases do
  @moduledoc """
  Usecases клиента склада: создать позицию, переименовать, прочитать.

  Запись идёт в транзакции `Core.Helper.Transact`; чтение — через `Item.ReadRepo`
  собственной read-схемой над таблицей агрегата.
  """

  alias Core.Context
  alias Core.Helper.Transact
  alias Core.Result
  alias Core.Version
  alias Project.Domain.Inventory.Item
  alias Project.Infra.DAO

  require Core.Config

  @repo Core.Config.repo!(Item.Repo)
  @read_repo Core.Config.repo!(Item.ReadRepo)

  @doc "Создать позицию."
  @spec create(Item.Name.t(), Context.t()) :: Result.t(Item.t())

  def create(%Item.Name{} = name, %Context{} = context) do
    item = %Item{id: Item.ID.new(), version: Version.new(), name: name, status: :active}

    Transact.run(DAO, fn -> @repo.insert(item, context) end)
  end

  @doc "Переименовать позицию: чтение, мутация и запись — в одной транзакции."
  @spec rename(Item.ID.t(), Item.Name.t(), Context.t()) :: Result.t(Item.t())

  def rename(%Item.ID{} = id, %Item.Name{} = name, %Context{} = context) do
    Transact.run(DAO, fn ->
      with {:ok, item} <- @repo.get(id, :current, context) do
        item |> Item.rename(name) |> then(&@repo.save(&1, context))
      end
    end)
  end

  @doc "Прочитать позицию через read-репозиторий."
  @spec get(Item.ID.t(), Context.t()) :: Result.t(Item.View.t())

  def get(%Item.ID{} = id, %Context{} = context), do: @read_repo.get(id, :current, context)
end
