defmodule Project.Domain.Orders.Order.ReadRepo.Pg.Schema do
  @moduledoc "Ecto-схема read-модели заказа поверх таблицы проекции `order_list`."

  use Ecto.Schema

  alias Project.Domain.Orders.Order

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "order_list" do
    field :version, :integer
    field :item, :string
    field :status, :string
  end

  use Core.Repo.Pg.Schema,
    view: Order.View,
    id: Order.ID

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(t()) :: Order.View.t()

  def to_view(%__MODULE__{} = row) do
    %Order.View{id: row.id, version: row.version, item: row.item, status: row.status}
  end
end
