defmodule Project.Domain.Inventory.Item.Repo.Pg do
  @moduledoc "PostgreSQL-реализация write-репозитория позиции."

  alias Project.Domain.Inventory.Item

  use Core.Repo.Pg,
    behaviour: Item.Repo,
    schema: Item.Schema,
    to_entity: &Item.Schema.to_entity!/1,
    to_model: &Item.Schema.to_model!/1,
    to_id: &Item.Schema.dump_id/1,
    query: Item.Specs.base_query(),
    shadow_copy?: true,
    entity: Item,
    id: Item.ID,
    errors: Item.Errors

  @doc "Найти позицию по названию; версия проверяется здесь же."
  @impl true
  @spec get_by_name(Item.Name.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
          Core.Result.t(Item.t())

  def get_by_name(%Item.Name{} = name, version, %Core.Context{} = context, opts \\ [])
      when is_version(version) and is_list(opts) do
    Repo.Pg.get_by(@pg, Item.Specs.by_name(name), name, version, context, opts)
  end
end
