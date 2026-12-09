defmodule Project.Infra.DAO.Migrations.CreateInventoryItems do
  @moduledoc false
  use Ecto.Migration

  def up do
    create table(:inventory_items, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :text, null: false
      add :status, :text, null: false
      add :version, :integer, null: false
      add :created_at, :utc_datetime_usec, null: false, default: fragment("now()")
      add :updated_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    :ok
  end

  def down do
    drop table(:inventory_items)

    :ok
  end
end
