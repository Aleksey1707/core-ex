defmodule Project.Domain.Orders do
  @moduledoc """
  Заказы: оформление заказа клиентом и отгрузка.

  - Агрегаты: `Order` (event-sourced, история — самостоятельная ценность), `Shipment`
    (state-stored: отгрузка — следствие события заказа, её история не нужна).
  - Акторы: `Client` — оформление; подписчик `order.placed` — заведение отгрузки.
  - Read-модели: карточка заказа `Order.View` — проекция `Order.Projection` в `order_list`;
    индекс заказа `Index.View` — проекция `Index.Projection` в `order_index` с кешем
    `Index.ReadRepo.Cached`; отгрузка читается собственной read-схемой над `order_shipments`.
  - Компоненты: реакция `Order.Reaction.Supervisor` + `Order.Reaction.Subscriber` на `orders`.
  - Другие контексты: нет.
  """

  use Boundary,
    deps: [Project.Authz, Project.Codec, Project.Infra],
    exports: [
      Order.Client.Usecases,
      Order.ID,
      Order.Item,
      Order.View,
      {Order.Event, []},
      Order.Outbox,
      Shipment.View,
      Supervision
    ]

  @doc "Плагины кодека контекста; склеивает их `Project.Codec.plugins/0`."
  @spec codec_plugins() :: [module()]

  def codec_plugins do
    [
      Project.Domain.Orders.Order.Event.Codec,
      Project.Domain.Orders.Order.View.Codec,
      Project.Domain.Orders.Index.View.Codec,
      Project.Domain.Orders.Shipment.Codec,
      Project.Domain.Orders.Shipment.View.Codec
    ]
  end

  @doc "Пространства разрешений контекста; склеивает их `ProjectApp.authz_namespaces/0`."
  @spec authz_namespaces() :: [{atom(), {String.t(), [atom()]}}]

  def authz_namespaces, do: []
end
