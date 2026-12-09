defmodule Project.Domain.Orders.Order do
  @moduledoc """
  Заказ — event-sourced агрегат профиля `app-es`.

  История заказа имеет самостоятельную ценность (аудит оформления и отгрузки), поэтому состояние
  восстанавливается из событий, а не хранится строкой. Команда одна — `Cmd.Place`; событие
  `Event.Placed` уходит в outbox и в проекцию `Order.Projection`.
  """

  alias Core.Version
  alias Project.Domain.Orders.Errors
  alias Project.Domain.Orders.Order.Cmd
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Order.ID
  alias Project.Domain.Orders.Order.Item
  alias Project.Domain.Orders.Order.Status

  use Core.Es.Aggregate,
    event_codec: Project.Domain.Orders.Order.Event.Codec

  use Core.Struct,
    fields: [
      id: [prim: ID],
      version: [prim: Version, optional: true, default: nil],
      item: [prim: Item, optional: true, default: nil],
      status: [enum: Status, optional: true, default: nil]
    ]

  @impl true
  def decide(%Cmd.Place{item: item}, %__MODULE__{version: nil}),
    do: {:ok, [Event.Placed.draft(Event.Placed.Payload.new(item))]}

  def decide(%Cmd.Place{}, %__MODULE__{}),
    do: {:error, Errors.domain(__MODULE__, :already_exists, nil)}

  @impl true
  def evolve(state, %Event.Placed{payload: %Event.Placed.Payload{item: item}}),
    do: %{state | item: item, status: :placed}
end
