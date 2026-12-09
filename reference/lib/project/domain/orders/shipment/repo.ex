defmodule Project.Domain.Orders.Shipment.Repo do
  @moduledoc "Write-репозиторий отгрузки: state-stored агрегат без событий."

  use Core.Repo,
    only: [:get, :get!, :insert],
    entity: Project.Domain.Orders.Shipment,
    id: Project.Domain.Orders.Shipment.ID
end
