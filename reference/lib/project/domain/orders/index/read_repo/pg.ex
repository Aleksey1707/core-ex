defmodule Project.Domain.Orders.Index.ReadRepo.Pg do
  @moduledoc "PostgreSQL-реализация read-репозитория индекса заказа."

  alias Core.Config
  alias Project.Domain.Orders.Index
  alias Project.Domain.Orders.Order

  use Core.Repo.Pg,
    behaviour: Index.ReadRepo,
    schema: Index.Schema,
    to_view: &__MODULE__.to_view/1,
    to_id: &__MODULE__.dump_id/1,
    query: Index.Schema,
    id: Order.ID,
    errors: Project.Domain.Orders.Errors

  @doc "Строка БД → представление; read-путь не валидирует домен."
  @spec to_view(Index.Schema.t()) :: Index.View.t()

  def to_view(%Index.Schema{} = row) do
    %Index.View{id: row.id, version: row.version, item: row.item, status: row.status}
  end

  @doc "Доменный ID → значение для колонки binary_id."
  @spec dump_id(Order.ID.t()) :: String.t()

  def dump_id(%Order.ID{} = id), do: Config.codec().dump(id)
end
