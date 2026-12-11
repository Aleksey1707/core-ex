defmodule Project.Domain.Orders.Order do
  @moduledoc """
  Заказ — event-sourced агрегат профиля `app-es`.

  История заказа имеет самостоятельную ценность (аудит оформления и отгрузки), поэтому состояние
  восстанавливается из событий, а не хранится строкой. Команды — `Cmd.Place` и `Cmd.ChangeItem`;
  события `Event.Placed` и `Event.ItemChanged` уходят в outbox и в проекции `Order.Projection` и
  `Index.Projection`.
  """

  alias Core.Version
  alias Project.Domain.Orders.Errors
  alias Project.Domain.Orders.Order.Cmd
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Order.ID
  alias Project.Domain.Orders.Order.Item

  use Core.Es.Aggregate,
    event_codec: Project.Domain.Orders.Order.Event.Codec

  defmodule Status do
    @moduledoc """
    Статус заказа

    | Значение | Описание |
    |---|---|
    | `:placed` | заказ оформлен |
    | `:shipped` | заказ отгружен |
    """

    use Core.Enum,
      name: "Статус заказа",
      values: ~w(placed shipped)a
  end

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

  def decide(%Cmd.ChangeItem{item: item}, %__MODULE__{version: version}) when not is_nil(version),
    do: {:ok, [Event.ItemChanged.draft(Event.ItemChanged.Payload.new(item))]}

  def decide(%Cmd.ChangeItem{}, %__MODULE__{}),
    do: {:error, Errors.domain(__MODULE__, :not_found, nil)}

  @impl true
  def evolve(state, %Event.Placed{payload: %Event.Placed.Payload{item: item}}),
    do: %{state | item: item, status: :placed}

  def evolve(state, %Event.ItemChanged{payload: %Event.ItemChanged.Payload{item: item}}),
    do: %{state | item: item}
end
