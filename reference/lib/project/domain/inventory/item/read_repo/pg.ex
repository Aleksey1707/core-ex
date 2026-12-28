defmodule Project.Domain.Inventory.Item.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория позиции."

  alias Core.Config
  alias Project.Domain.Inventory.Item

  use Core.Repo.Pg,
    behaviour: Item.ReadRepo,
    schema: Item.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Item.Specs.base_query(),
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

  @doc "Найти позицию по названию; версия проверяется здесь же."
  @impl true
  @spec get_by_name(Item.Name.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
          Core.Result.t(Item.View.t())

  def get_by_name(%Item.Name{} = name, version, %Core.Context{} = context, opts \\ [])
      when is_version(version) and is_list(opts) do
    Repo.Pg.get_by(@pg, Item.Specs.by_name(name), name, version, context, opts)
  end
end
