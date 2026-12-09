defmodule Project.Domain.Inventory.Item.Repo.Pg do
  @moduledoc "PostgreSQL-реализация write-репозитория позиции."

  alias Project.Domain.Inventory.Item

  use Core.Repo.Pg,
    behaviour: Item.Repo,
    schema: Item.Repo.Pg.Schema,
    to_entity: &Item.Repo.Pg.Schema.to_entity!/1,
    to_model: &Item.Repo.Pg.Schema.to_model!/1,
    to_id: &Item.Repo.Pg.Schema.dump_id/1,
    query: Item.Repo.Pg.Schema,
    shadow_copy?: true,
    entity: Item,
    id: Item.ID,
    errors: Item.Errors
end
