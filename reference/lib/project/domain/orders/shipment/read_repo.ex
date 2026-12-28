defmodule Project.Domain.Orders.Shipment.ReadRepo do
  @moduledoc "Read-репозиторий отгрузки: каноническая `Shipment.Schema` над её таблицей."

  use Core.Repo,
    only: :read,
    view: Project.Domain.Orders.Shipment.View,
    id: Project.Domain.Orders.Shipment.ID

  @doc "Найти отгрузку по идентификатору заказа с проверкой версии."
  @callback get_by_order_id(
              Project.Domain.Orders.Order.ID.t(),
              Core.Version.expected(),
              Core.Context.t(),
              keyword()
            ) :: Core.Result.t(Project.Domain.Orders.Shipment.View.t())
end
