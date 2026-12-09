defmodule Project.Domain.Orders.Order.ID do
  @moduledoc "Идентификатор заказа."

  use Core.Prim.UUID,
    name: "Заказ",
    version: 7
end
