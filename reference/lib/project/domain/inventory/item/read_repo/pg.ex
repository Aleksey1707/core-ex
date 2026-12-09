defmodule Project.Domain.Inventory.Item.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория позиции."

  alias Project.Domain.Inventory.Item

  use Core.Repo.Pg,
    behaviour: Item.ReadRepo,
    schema: Item.ReadRepo.Pg.Schema,
    to_view: &Item.ReadRepo.Pg.Schema.to_view/1,
    to_id: &Item.ReadRepo.Pg.Schema.dump_id/1,
    query: Item.ReadRepo.Pg.Schema,
    id: Item.ID,
    errors: Item.Errors
end
