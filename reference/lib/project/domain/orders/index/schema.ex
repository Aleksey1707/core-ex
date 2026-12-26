defmodule Project.Domain.Orders.Index.Schema do
  @moduledoc "Ecto-схема read-модели индекса заказа поверх таблицы проекции `order_index`."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "order_index" do
    field :version, :integer
    field :item, :string
    field :status, :string
  end

  @typedoc "Строка таблицы `order_index`."
  @type t :: %__MODULE__{}
end
