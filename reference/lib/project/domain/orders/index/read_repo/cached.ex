defmodule Project.Domain.Orders.Index.ReadRepo.Cached do
  @moduledoc """
  Кеширующий фасад read-репозитория индекса заказа.

  Подменяет `Index.ReadRepo.Pg` в `Core.Config.repo!/1`; конфиг — `config :project,
  Project.Domain.Orders.Index.ReadRepo.Cached, store:, ttl_ms:`. Кеш гасит инвалидатор
  `Index.ReadRepo.Invalidator` по записям outbox `Order.Outbox`.
  """

  use Core.Cache.ReadRepo,
    behaviour: Project.Domain.Orders.Index.ReadRepo
end
