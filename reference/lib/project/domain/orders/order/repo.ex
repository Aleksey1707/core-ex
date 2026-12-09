defmodule Project.Domain.Orders.Order.Repo do
  @moduledoc "Write-репозиторий заказа: поток событий `es_events`."

  use Core.Es.Aggregate.Repo,
    aggregate: Project.Domain.Orders.Order
end
