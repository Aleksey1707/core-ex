defmodule Project.Infra.DAO.Migrations.CreateOrderShipments do
  @moduledoc false
  use Ecto.Migration

  def up do
    create table(:order_shipments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :order_id, :binary_id, null: false
      add :item, :text, null: false
      add :status, :text, null: false
      add :version, :integer, null: false
      add :created_at, :utc_datetime_usec, null: false, default: fragment("now()")
      add :updated_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    :ok
  end

  def down do
    drop table(:order_shipments)

    :ok
  end
end
