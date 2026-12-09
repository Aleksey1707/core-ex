defmodule Project.Domain.Orders.Order.Item do
  @moduledoc "Позиция заказа, которую заказывает клиент."

  use Core.Prim.String,
    name: "Позиция заказа",
    min_len: 1,
    max_len: 120
end
