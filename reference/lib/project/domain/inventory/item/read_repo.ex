defmodule Project.Domain.Inventory.Item.ReadRepo do
  @moduledoc "Read-репозиторий позиции: представление из примитивных значений."

  alias Project.Domain.Inventory.Item

  use Core.Repo,
    only: :read,
    view: Item.View,
    id: Item.ID

  @doc "Найти позицию по названию с проверкой версии."
  @callback get_by_name(Item.Name.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
              Core.Result.t(Item.View.t())
end
