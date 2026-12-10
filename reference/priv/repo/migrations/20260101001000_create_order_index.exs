defmodule Project.Infra.DAO.Migrations.CreateOrderIndex do
  @moduledoc false
  use Ecto.Migration

  def up do
    create table(:order_index, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :version, :integer, null: false
      add :item, :text, null: false
      add :status, :text, null: false
      add :updated_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    :ok
  end

  def down do
    drop table(:order_index)

    :ok
  end
end
