defmodule Project.Domain.Orders.Shipment.View do
  @moduledoc "Представление отгрузки: строка `order_shipments` примитивными значениями."

  use Core.View,
    fields: [
      id: [prim: Project.Domain.Orders.Shipment.ID],
      version: [type: :pos_integer],
      order_id: [prim: Project.Domain.Orders.Order.ID],
      item: [prim: Project.Domain.Orders.Order.Item],
      status: [type: :string]
    ]
end
