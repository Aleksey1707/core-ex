defmodule Project.Domain.Inventory.Item.Status do
  @moduledoc """
  Статус позиции

  | Значение | Описание |
  |---|---|
  | `:active` | позиция доступна |
  | `:archived` | позиция в архиве |
  """

  use Core.Enum,
    name: "Статус позиции",
    values: ~w(active archived)a
end
