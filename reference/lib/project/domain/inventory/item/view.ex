defmodule Project.Domain.Inventory.Item.View do
  @moduledoc """
  Представление позиции: read-схема над таблицей агрегата, без проекции.

  Значения — примитивные; `version` — номер оптимистичной блокировки строки.
  """

  use Core.View,
    fields: [
      id: [prim: Project.Domain.Inventory.Item.ID],
      version: [type: :pos_integer],
      name: [prim: Project.Domain.Inventory.Item.Name],
      status: [type: :string]
    ]
end
