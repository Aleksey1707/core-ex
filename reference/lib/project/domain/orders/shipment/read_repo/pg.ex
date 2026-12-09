defmodule Project.Domain.Orders.Shipment.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория отгрузки."

  alias Project.Domain.Orders.Shipment

  use Core.Repo.Pg,
    behaviour: Shipment.ReadRepo,
    schema: Shipment.ReadRepo.Pg.Schema,
    to_view: &Shipment.ReadRepo.Pg.Schema.to_view/1,
    to_id: &Shipment.ReadRepo.Pg.Schema.dump_id/1,
    query: Shipment.ReadRepo.Pg.Schema,
    id: Shipment.ID,
    errors: Project.Domain.Orders.Errors
end
