defmodule Project.Domain.Orders.Shipment.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория отгрузки."

  alias Core.Config
  alias Project.Domain.Orders.Shipment

  use Core.Repo.Pg,
    behaviour: Shipment.ReadRepo,
    schema: Shipment.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Shipment.Schema,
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
end
