defmodule Project.Domain.Orders.Shipment do
  @moduledoc """
  Отгрузка — state-stored агрегат реакции на `order.placed`.

  Состояние важнее пути к нему: аудитом служит уже история заказа, поэтому строка отгрузки пишется
  generic-репозиторием `Core.Repo.Pg` без событий и outbox.
  """

  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Shipment.ID
  alias Project.Domain.Orders.Shipment.Status

  use Core.Struct,
    fields: [
      id: [prim: ID],
      version: [prim: Version],
      order_id: [prim: Order.ID],
      item: [prim: Order.Item],
      status: [enum: Status]
    ]
end
