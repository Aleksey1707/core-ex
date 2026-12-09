defmodule Project.Domain.Orders.Order.Event.Placed do
  @moduledoc "Заказ оформлен."

  alias Project.Domain.Orders.Order

  defmodule Payload do
    @moduledoc "Нагрузка `Placed`: позиция заказа."

    use Core.Es.Event.Payload,
      fields: [item: [prim: Order.Item]]
  end

  use Core.Es.Event,
    family: Order.Event,
    payload: Payload
end
