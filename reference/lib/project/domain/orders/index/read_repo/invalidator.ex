defmodule Project.Domain.Orders.Index.ReadRepo.Invalidator do
  @moduledoc """
  Инвалидатор кеша индекса заказа по записям outbox `Order.Outbox`.

  Политика `:id`: событие гасит ключ своего агрегата. `await:` — проекция `Index.Projection`:
  инвалидация идёт не раньше чекпоинта, и следующий промах читает уже обновлённую строку.
  """

  alias Project.Domain.Orders.Index
  alias Project.Domain.Orders.Order

  use Core.Cache.Invalidator,
    cache: Index.ReadRepo.Cached,
    topics: [{Order.Outbox, policy: :id, await: Index.Projection}]
end
