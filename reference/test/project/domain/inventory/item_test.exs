defmodule Project.Domain.Inventory.ItemTest do
  @moduledoc "Сценарий `app-crud`: доменное решение `Inventory.Item` без БД."

  use ExUnit.Case,
    async: true

  alias Core.Version
  alias Project.Domain.Inventory.Item

  setup do
    {:ok, name} = Item.Name.new("Виджет")

    %{name: name}
  end

  test "new/1 заводит активную позицию первой версии", %{name: name} do
    assert %Item{id: %Item.ID{}, version: %Version{value: 1}, name: ^name, status: :active} =
             Item.new(name)
  end

  test "new/1 выдаёт UUID v7", %{name: name} do
    %Item{id: id} = Item.new(name)

    assert Core.Prim.unwrap(id) =~ ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/
  end

  test "два вызова new/1 дают разные id", %{name: name} do
    assert %Item{id: first} = Item.new(name)
    assert %Item{id: second} = Item.new(name)
    assert first != second
  end
end
