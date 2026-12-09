defmodule Project.Domain.Orders.Order.Outbox do
  @moduledoc "Маппинг событий заказа в очередь `orders`."

  use Core.Es.Outbox,
    topic: "orders",
    family: Project.Domain.Orders.Order.Event
end
