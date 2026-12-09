defmodule Project.Infra.DAO.Migrations.AddInventoryNote do
  @moduledoc false
  use Ecto.Migration

  def up do
    alter table(:inventory_items) do
      add :note, :text
    end

    :ok
  end

  def down do
    alter table(:inventory_items) do
      remove :note
    end

    :ok
  end
end
