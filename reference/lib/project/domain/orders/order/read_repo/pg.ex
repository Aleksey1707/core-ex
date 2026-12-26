defmodule Project.Domain.Orders.Order.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория заказа."

  alias Core.Config
  alias Project.Domain.Orders.Order

  use Core.Repo.Pg,
    behaviour: Order.ReadRepo,
    schema: Order.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Order.Schema,
    id: Order.ID,
    errors: Project.Domain.Orders.Errors

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(Order.Schema.t()) :: Order.View.t()

  def to_view(%Order.Schema{} = row) do
    %Order.View{id: row.id, version: row.version, item: row.item, status: row.status}
  end

  @doc "Доменный ID → значение для колонки binary_id."
  @spec dump_id(Order.ID.t()) :: String.t()

  def dump_id(%Order.ID{} = id), do: Config.codec().dump(id)
end
