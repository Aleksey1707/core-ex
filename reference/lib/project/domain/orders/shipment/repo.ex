defmodule Project.Domain.Orders.Shipment.Repo do
  @moduledoc "Write-репозиторий отгрузки: state-stored агрегат без событий."

  use Core.Repo,
    only: [:get, :get!, :insert],
    entity: Project.Domain.Orders.Shipment,
    id: Project.Domain.Orders.Shipment.ID

  @doc "Найти отгрузку по идентификатору заказа с проверкой версии."
  @callback get_by_order_id(
              Project.Domain.Orders.Order.ID.t(),
              Core.Version.expected(),
              Core.Context.t(),
              keyword()
            ) :: Core.Result.t(Project.Domain.Orders.Shipment.t())
end
