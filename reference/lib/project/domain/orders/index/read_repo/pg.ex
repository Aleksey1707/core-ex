defmodule Project.Domain.Orders.Index.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория индекса заказа."

  alias Project.Domain.Orders.Index
  alias Project.Domain.Orders.Order

  use Core.Repo.Pg,
    behaviour: Index.ReadRepo,
    schema: Index.ReadRepo.Pg.Schema,
    to_view: &Index.ReadRepo.Pg.Schema.to_view/1,
    to_id: &Index.ReadRepo.Pg.Schema.dump_id/1,
    query: Index.ReadRepo.Pg.Schema,
    id: Order.ID,
    errors: Project.Domain.Orders.Errors
end
