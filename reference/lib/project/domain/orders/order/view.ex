defmodule Project.Domain.Orders.Order.View do
  @moduledoc """
  Представление заказа: строка read-модели `order_list`.

  Значения примитивные; `version` — номер последнего события потока, которое увидела проекция.
  """

  use Core.View,
    fields: [
      id: [prim: Project.Domain.Orders.Order.ID],
      version: [type: :pos_integer],
      item: [prim: Project.Domain.Orders.Order.Item],
      status: [type: :string]
    ]
end
