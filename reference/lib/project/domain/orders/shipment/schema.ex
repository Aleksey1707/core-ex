defmodule Project.Domain.Orders.Shipment.Schema do
  @moduledoc "Каноническая Ecto-схема таблицы `order_shipments`: общая для write- и read-пути."

  use Ecto.Schema

  import Ecto.Changeset

  alias Core.Config
  alias Core.Version
  alias Project.Domain.Orders.Order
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
    entity: Shipment,
    id: Shipment.ID

  @doc "Доменная отгрузка из строки БД."
  @spec to_entity(t()) :: Core.Result.t(Shipment.t())

  def to_entity(%__MODULE__{} = row) do
    with {:ok, id} <- Shipment.ID.new(row.id),
         {:ok, order_id} <- Order.ID.new(row.order_id),
         {:ok, item} <- Order.Item.new(row.item),
         {:ok, version} <- Version.new(row.version),
         {:ok, status} <- Shipment.Status.cast(row.status) do
      {:ok, %Shipment{id: id, version: version, order_id: order_id, item: item, status: status}}
    end
  end

  @doc "Доменная отгрузка → map для changeset."
  @spec to_model(Shipment.t()) :: Core.Result.t(map())

  def to_model(%Shipment{} = shipment) do
    dumped = Config.codec().dump(shipment)

    {:ok,
     %{
       id: dumped["id"],
       order_id: dumped["order_id"],
       item: dumped["item"],
       status: Atom.to_string(dumped["status"]),
       version: dumped["version"]
     }}
  end

  @doc "Changeset записи отгрузки."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()

  def changeset(schema, attrs) do
    schema
    |> cast(attrs, ~w(id order_id item status version)a)
    |> validate_required(~w(id order_id item status version)a)
  end
end
