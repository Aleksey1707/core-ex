defmodule Project.Domain.Inventory.Item.Client.UsecasesTest do
  @moduledoc "Сценарий `app-crud`: команда state-stored агрегата и чтение по канонической схеме."

  use ProjectTest.DataCase,
    async: true

  import ProjectTest.Fixtures

  alias Core.Version
  alias Project.Domain.Inventory.Item
  alias Project.Domain.Inventory.Item.Client.Usecases
  alias Project.ContextFactory

  test "create → read → rename → read" do
    context = ContextFactory.system()

    assert {:ok, %Item{id: id, version: %Version{value: 1}, name: %Item.Name{}, status: :active}} =
             Usecases.create(item_name("Виджет"), context)

    assert {:ok, %Item.View{id: view_id, name: "Виджет", version: 1, status: "active"}} =
             Usecases.get(id, context)

    assert view_id == Core.Prim.unwrap(id)

    assert {:ok, %Item{version: %Version{value: 2}, name: %Item.Name{}}} =
             Usecases.rename(id, item_name("Гаджет"), context)

    assert {:ok, %Item.View{name: "Гаджет", version: 2}} = Usecases.get(id, context)
  end

  test "чтение несуществующей позиции — доменная ошибка каталога контекста" do
    context = ContextFactory.system()
    id = Item.ID.new()

    assert {:error, %Core.Error{kind: :domain, ns: :inventory, code: :not_found}} =
             Usecases.get(id, context)
  end

  test "общий предикат by_name работает в write и read" do
    context = ContextFactory.system()
    name = item_name("Виджет")

    assert {:ok, %Item{id: id}} = Usecases.create(name, context)

    assert {:ok, %Item{id: ^id}} = Item.Repo.Pg.get_by_name(name, :current, context)

    assert {:ok, %Item.View{id: view_id, name: "Виджет"}} =
             Item.ReadRepo.Pg.get_by_name(name, :current, context)

    assert view_id == Core.Prim.unwrap(id)
  end
end
