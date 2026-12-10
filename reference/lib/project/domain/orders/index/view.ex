defmodule Project.Domain.Orders.Index.View do
  @moduledoc """
  Представление индекса заказов: строка read-модели `order_index`.

  Значения примитивные; `version` — номер последнего события потока, которое увидела проекция.
  Индекс не ждёт ни одна команда, поэтому он кешируется фасадом `Index.ReadRepo.Cached`.
  """

  use Core.View,
    fields: [
      id: [prim: Project.Domain.Orders.Order.ID],
      version: [type: :pos_integer],
      item: [prim: Project.Domain.Orders.Order.Item],
      status: [type: :string]
    ]
end
