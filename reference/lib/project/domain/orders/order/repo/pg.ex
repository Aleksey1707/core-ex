defmodule Project.Domain.Orders.Order.Repo.Pg do
  @moduledoc "PostgreSQL-реализация write-репозитория заказа."

  alias Project.Domain.Orders.Order

  use Core.Es.Aggregate.Repo.Pg,
    behaviour: Order.Repo,
    errors: Project.Domain.Orders.Errors,
    outbox: Order.Outbox
end
