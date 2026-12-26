defmodule Project.Domain.Inventory.Item.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория позиции."

  alias Core.Config
  alias Project.Domain.Inventory.Item

  use Core.Repo.Pg,
    behaviour: Item.ReadRepo,
    schema: Item.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Item.Schema,
    id: Item.ID,
    errors: Item.Errors

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(Item.Schema.t()) :: Item.View.t()

  def to_view(%Item.Schema{} = row) do
    %Item.View{id: row.id, version: row.version, name: row.name, status: row.status}
  end

  @doc "Доменный ID → значение для колонки binary_id."
  @spec dump_id(Item.ID.t()) :: String.t()

  def dump_id(%Item.ID{} = id), do: Config.codec().dump(id)
end
