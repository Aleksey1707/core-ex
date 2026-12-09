defmodule Project.Domain.Inventory.Item.Repo do
  @moduledoc "Write-репозиторий позиции: state-stored агрегат без событий."

  alias Project.Domain.Inventory.Item

  use Core.Repo,
    only: [:get, :get!, :insert, :update, :save],
    entity: Item,
    id: Item.ID
end
