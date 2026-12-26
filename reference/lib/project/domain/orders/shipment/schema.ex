defmodule Project.Domain.Orders.Shipment.Schema do
  @moduledoc "Ecto-схема read-модели отгрузки поверх таблицы `order_shipments`."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "order_shipments" do
    field :order_id, :binary_id
    field :item, :string
    field :status, :string
    field :version, :integer
  end

  @typedoc "Строка таблицы `order_shipments`."
  @type t :: %__MODULE__{}
end
