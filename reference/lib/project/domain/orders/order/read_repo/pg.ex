defmodule Project.Domain.Orders.Order.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория заказа."

  alias Project.Domain.Orders.Order

  use Core.Repo.Pg,
    behaviour: Order.ReadRepo,
    schema: Order.ReadRepo.Pg.Schema,
    to_view: &Order.ReadRepo.Pg.Schema.to_view/1,
    to_id: &Order.ReadRepo.Pg.Schema.dump_id/1,
    query: Order.ReadRepo.Pg.Schema,
    id: Order.ID,
    errors: Project.Domain.Orders.Errors
end
