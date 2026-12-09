defmodule Project.Domain.Orders.Order.Reaction.Supervisor do
  @moduledoc """
  Компонент реакции на `order.placed`: дерево подписчиков топика `orders`.

  Читатель — `Core.Mq.Stream.Reader` (`reference` без живого брокера его не поднимает). Список
  подписчиков одна функция — `subscribers/0`: её же зовёт `Core.Outbox.Test.drain/2` в check и
  тестах, поэтому тест проверяет тех подписчиков, что работают в проде.
  """

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias Project.Domain.Orders.Order.Reaction.Subscriber

  @doc "Подписчики компонента в форме `Core.PubSub.MqSubscriberReliable`."
  @spec subscribers() :: [keyword()]

  def subscribers, do: [Subscriber.opts()]

  @doc "Опции дерева подписчиков; их же принимает `Core.PubSub.MqSubscriberReliable.Supervisor.watch_list/1`."
  @spec opts() :: keyword()

  def opts do
    [enabled: enabled?(), component: "order-reaction", name: __MODULE__, topics: topics()]
  end

  @doc "Элементы дерева приложения: выключенный компонент не занимает место в супервизоре."
  @spec children() :: [Supervisor.child_spec() | {module(), term()}]

  def children do
    if enabled?(), do: [{SubscriberSupervisor, opts()}], else: []
  end

  @doc "Процессы компонента под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: SubscriberSupervisor.watch_list(opts())

  @doc "Читатели RabbitMQ Stream дерева реакции."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: SubscriberSupervisor.stream_readers(opts())

  @doc "Читатели Kafka дерева реакции."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: SubscriberSupervisor.kafka_readers(opts())

  @doc "DLQ-читатели дерева реакции."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: SubscriberSupervisor.dlq_readers(opts())

  # ---

  defp enabled?, do: :project_app |> Application.get_env(__MODULE__, []) |> Keyword.get(:enabled, false)

  defp topics, do: Enum.map(subscribers(), &[reader: reader(&1), subscriber: &1])

  defp reader(subscriber) do
    {Core.Mq.Stream.Reader,
     topic: subscriber[:topic], subscriber_name: "order-reaction", name: Module.concat(__MODULE__, Reader)}
  end
end
