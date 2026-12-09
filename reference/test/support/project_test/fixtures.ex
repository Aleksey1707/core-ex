defmodule ProjectTest.Fixtures do
  @moduledoc "Доменные фикстуры reference-приложения."

  alias Project.Domain.Inventory.Item

  @doc "Название позиции; при ошибке — raise."
  @spec item_name(String.t()) :: Item.Name.t()

  def item_name(value \\ "Виджет"), do: Item.Name.new!(value)
end
