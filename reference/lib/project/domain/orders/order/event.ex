defmodule Project.Domain.Orders.Order.Event do
  @moduledoc "События заказа."

  alias Project.Domain.Orders.ActorID
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Event.ItemChanged
  alias Project.Domain.Orders.Order.Event.Placed

  use Core.Es.Event.Family,
    aggregate: Order,
    aggregate_id: Order.ID,
    by: ActorID,
    codec: Order.Event.Codec

  @type t :: Placed.t() | ItemChanged.t()
end
