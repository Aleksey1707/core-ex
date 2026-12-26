defmodule Project.Domain.Orders.Order.Schema do
  @moduledoc "Ecto-схема read-модели заказа поверх таблицы проекции `order_list`."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "order_list" do
    field :version, :integer
    field :item, :string
    field :status, :string
  end

  @typedoc "Строка таблицы `order_list`."
  @type t :: %__MODULE__{}
end
