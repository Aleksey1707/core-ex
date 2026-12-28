defmodule Project.Domain.Inventory.Item.Repo do
  @moduledoc "Write-репозиторий позиции: state-stored агрегат без событий."

  alias Project.Domain.Inventory.Item

  use Core.Repo,
    only: [:get, :get!, :insert, :update, :save],
    entity: Item,
    id: Item.ID

  @doc "Найти позицию по названию с проверкой версии."
  @callback get_by_name(Item.Name.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
              Core.Result.t(Item.t())
end
