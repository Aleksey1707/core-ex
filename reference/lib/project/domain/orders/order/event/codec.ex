defmodule Project.Domain.Orders.Order.Event.Codec do
  @moduledoc "Кодек событий заказа: тип `order`, тег `order.placed`."

  alias Project.Domain.Orders.Order.Event

  @tag_by_mod %{
    Event.Placed => "order.placed",
    Event.ItemChanged => "order.item_changed"
  }

  use Core.Es.Event.Codec,
    family: Event,
    type: "order",
    tags: @tag_by_mod
end
