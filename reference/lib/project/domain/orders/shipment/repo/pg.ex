defmodule Project.Domain.Orders.Shipment.Repo.Pg do
  @moduledoc "PostgreSQL-реализация write-репозитория отгрузки."

  alias Project.Domain.Orders.Shipment

  use Core.Repo.Pg,
    behaviour: Shipment.Repo,
    schema: Shipment.Repo.Pg.Schema,
    to_entity: &Shipment.Repo.Pg.Schema.to_entity!/1,
    to_model: &Shipment.Repo.Pg.Schema.to_model!/1,
    to_id: &Shipment.Repo.Pg.Schema.dump_id/1,
    query: Shipment.Repo.Pg.Schema,
    shadow_copy?: true,
    entity: Shipment,
    id: Shipment.ID,
    errors: Project.Domain.Orders.Errors
end
