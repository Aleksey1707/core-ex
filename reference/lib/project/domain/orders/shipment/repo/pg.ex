defmodule Project.Domain.Orders.Shipment.Repo.Pg do
  @moduledoc "PostgreSQL-реализация write-репозитория отгрузки."

  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Shipment

  use Core.Repo.Pg,
    behaviour: Shipment.Repo,
    schema: Shipment.Schema,
    to_entity: &Shipment.Schema.to_entity!/1,
    to_model: &Shipment.Schema.to_model!/1,
    to_id: &Shipment.Schema.dump_id/1,
    query: Shipment.Specs.base_query(),
    shadow_copy?: true,
    entity: Shipment,
    id: Shipment.ID,
    errors: Project.Domain.Orders.Errors

  @doc "Найти отгрузку по идентификатору заказа; версия проверяется здесь же."
  @impl true
  @spec get_by_order_id(Order.ID.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
          Core.Result.t(Shipment.t())

  def get_by_order_id(%Order.ID{} = order_id, version, %Core.Context{} = context, opts \\ [])
      when is_version(version) and is_list(opts) do
    Repo.Pg.get_by(@pg, Shipment.Specs.by_order_id(order_id), order_id, version, context, opts)
  end
end
