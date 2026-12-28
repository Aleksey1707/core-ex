defmodule Project.Domain.Orders.Shipment.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория отгрузки."

  alias Core.Config
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Shipment

  use Core.Repo.Pg,
    behaviour: Shipment.ReadRepo,
    schema: Shipment.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Shipment.Specs.base_query(),
    id: Shipment.ID,
    errors: Project.Domain.Orders.Errors

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(Shipment.Schema.t()) :: Shipment.View.t()

  def to_view(%Shipment.Schema{} = row) do
    %Shipment.View{
      id: row.id,
      version: row.version,
      order_id: row.order_id,
      item: row.item,
      status: row.status
    }
  end

  @doc "Доменный ID → значение для колонки binary_id."
  @spec dump_id(Shipment.ID.t()) :: String.t()

  def dump_id(%Shipment.ID{} = id), do: Config.codec().dump(id)

  @doc "Найти отгрузку по идентификатору заказа; версия проверяется здесь же."
  @impl true
  @spec get_by_order_id(Order.ID.t(), Core.Version.expected(), Core.Context.t(), keyword()) ::
          Core.Result.t(Shipment.View.t())

  def get_by_order_id(%Order.ID{} = order_id, version, %Core.Context{} = context, opts \\ [])
      when is_version(version) and is_list(opts) do
    Repo.Pg.get_by(@pg, Shipment.Specs.by_order_id(order_id), order_id, version, context, opts)
  end
end
