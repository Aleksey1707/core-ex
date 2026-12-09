defmodule Project.Domain.Inventory.Item.ReadRepo.Pg.Schema do
  @moduledoc "Собственная read-схема позиции поверх таблицы write-пути."

  use Ecto.Schema

  alias Project.Domain.Inventory.Item

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "inventory_items" do
    field :name, :string
    field :status, :string
    field :version, :integer
  end

  use Core.Repo.Pg.Schema,
    view: Item.View,
    id: Item.ID

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(t()) :: Item.View.t()

  def to_view(%__MODULE__{} = row) do
    %Item.View{id: row.id, version: row.version, name: row.name, status: row.status}
  end
end
