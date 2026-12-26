defmodule Project.Domain.Orders.Shipment.ReadRepo do
  @moduledoc "Read-репозиторий отгрузки: read-схема `Shipment.Schema` над её таблицей."

  use Core.Repo,
    only: :read,
    view: Project.Domain.Orders.Shipment.View,
    id: Project.Domain.Orders.Shipment.ID
end
