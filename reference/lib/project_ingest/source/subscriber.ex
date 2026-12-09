defmodule ProjectIngest.Source.Subscriber do
  @moduledoc """
  Подписчик внешнего топика: разобранная запись уходит в usecase заказов.

  Вход не меняет состояние сам и не решает доменных правил: заказ создаёт
  `Project.Domain.Orders.Order.Client.Usecases.place/4`. Исход явный: `:ok` после создания,
  `{:skip, :duplicate}` на повторную запись (доставка at-least-once), `{:error, _}` для сбоя,
  который повтор может починить.
  """

  alias Core.Context
  alias Core.Error
  alias Core.PubSub
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Client.Usecases
  alias ProjectIngest.Source.Parser

  @topic "ingest.orders"
  @subscriber_name "ingest"

  @doc "Топик внешнего источника."
  @spec topic() :: String.t()

  def topic, do: @topic

  @doc """
  Имя подписчика компонента: курсор источника и `subscriber_name:` DLQ-writer'а.

  Перечитывание DLQ идёт под тем же именем — оно отличает записи компонента от чужих, — но
  отдельным процессом-подписчиком.
  """
  @spec subscriber_name() :: Core.Mq.SubscriberName.t()

  def subscriber_name, do: Core.Mq.SubscriberName.new!(@subscriber_name)

  @doc """
  Опции подписчика — одна функция для дерева, `check.exs` и тестов.

  `from_message` — разбор чужого формата; событие своего приложения сюда не приходит.
  """
  @spec opts() :: keyword()

  def opts do
    [
      name: __MODULE__,
      topic: @topic,
      from_message: &Parser.from_message/1,
      on_message: &__MODULE__.on_message/3
    ]
  end

  @doc "Разобранная запись → usecase заказов."
  @spec on_message(Parser.parsed(), term(), Context.t()) :: PubSub.handler_result()

  def on_message({%Order.ID{} = id, %Order.Item{} = item}, _data, %Context{} = context) do
    case Usecases.place(id, item, context, wait: :none) do
      {:ok, _result} -> :ok
      {:error, %Error{ns: :orders, code: :already_exists}} -> {:skip, :duplicate}
      {:error, %Error{} = error} -> {:error, error}
    end
  end
end
