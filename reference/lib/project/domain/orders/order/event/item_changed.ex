defmodule Project.Domain.Orders.Order.Event.ItemChanged do
  @moduledoc "Позиция заказа изменена."

  alias Project.Domain.Orders.Order

  defmodule Payload do
    @moduledoc "Нагрузка `ItemChanged`: новая позиция заказа."

    use Core.Es.Event.Payload,
      fields: [item: [prim: Order.Item]]
  end

  use Core.Es.Event,
    family: Order.Event,
    payload: Payload
end
