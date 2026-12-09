defmodule Project.Domain.Orders.Order.Reaction.Subscriber do
  @moduledoc """
  Подписчик `orders`: по `order.placed` заводит отгрузку.

  Правило потребителя живёт здесь, а не в домене: тег события — это адрес доставки, а не инвариант
  заказа. Исход обработки явный: `:ok` после заведения (или повтора), `{:skip, :irrelevant_event}`
  для чужого тега, `{:error, _}` для сбоя, который повтор может починить.
  """

  alias Core.Context
  alias Core.Es.Event.Message
  alias Core.PubSub
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Shipment.Client.Usecases

  @doc """
  Опции подписчика — одна функция для дерева и для `Core.Outbox.Test.drain/2`.

  Без живого брокера дерево не поднимается (`enabled: false` у
  `Project.Domain.Orders.Order.Reaction.Supervisor`), доставку гонит дублёр.
  """
  @spec opts() :: keyword()

  def opts do
    [
      name: __MODULE__,
      topic: Order.Outbox.topic(),
      from_message: &Message.load(Order.Event, &1),
      on_message: &__MODULE__.on_message/3
    ]
  end

  @doc "Событие заказа → отгрузка."
  @spec on_message(Order.Event.t(), term(), Context.t()) :: PubSub.handler_result()

  def on_message(%Event.Placed{payload: %Event.Placed.Payload{item: item}} = event, _data, %Context{} = context) do
    case Usecases.create_from_order(event.aggregate_id, item, context) do
      {:ok, _shipment} -> :ok
      {:error, _} = error -> error
    end
  end

  def on_message(_event, _data, %Context{}), do: {:skip, :irrelevant_event}
end
