defmodule Project.Domain.Inventory.Item.ReadRepo do
  @moduledoc "Read-репозиторий позиции: представление из примитивных значений."

  alias Project.Domain.Inventory.Item

  use Core.Repo,
    only: :read,
    view: Item.View,
    id: Item.ID
end
