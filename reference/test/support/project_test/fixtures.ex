defmodule ProjectTest.Fixtures do
  @moduledoc "Доменные фикстуры reference-приложения."

  alias Project.Domain.Inventory.Item
  alias Project.Domain.Orders.Order

  @doc "Название позиции; при ошибке — raise."
  @spec item_name(String.t()) :: Item.Name.t()

  def item_name(value \\ "Виджет"), do: Item.Name.new!(value)

  @doc "Позиция заказа; при ошибке — raise."
  @spec order_item(String.t()) :: Order.Item.t()

  def order_item(value \\ "Виджет"), do: Order.Item.new!(value)
end
