defmodule Project.Domain.Orders.Shipment.ID do
  @moduledoc "Идентификатор отгрузки: совпадает с идентификатором заказа, поэтому повтор реакции не создаёт вторую строку."

  use Core.Prim.UUID,
    name: "Отгрузка",
    version: 7
end
