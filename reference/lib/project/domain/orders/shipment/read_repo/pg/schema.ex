defmodule Project.Domain.Orders.Shipment.ReadRepo.Pg.Schema do
  @moduledoc "Собственная read-схема отгрузки поверх таблицы write-пути."

  use Ecto.Schema

  alias Project.Domain.Orders.Shipment

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "order_shipments" do
    field :order_id, :binary_id
    field :item, :string
    field :status, :string
    field :version, :integer
  end

  use Core.Repo.Pg.Schema,
    view: Shipment.View,
    id: Shipment.ID

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(t()) :: Shipment.View.t()

  def to_view(%__MODULE__{} = row) do
    %Shipment.View{
      id: row.id,
      version: row.version,
      order_id: row.order_id,
      item: row.item,
      status: row.status
    }
  end
end
