defmodule Project.Domain.Inventory.Item.Schema do
  @moduledoc "Ecto-схема read-модели позиции поверх таблицы `inventory_items`."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "inventory_items" do
    field :name, :string
    field :status, :string
    field :version, :integer
  end

  @typedoc "Строка таблицы `inventory_items`."
  @type t :: %__MODULE__{}
end
