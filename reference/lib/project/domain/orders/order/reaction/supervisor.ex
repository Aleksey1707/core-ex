defmodule Project.Domain.Orders.Order.Reaction.Supervisor do
  @moduledoc """
  Корень компонента реакции на `order.placed`: дерево подписчиков топика `orders`.

  Читатель — `Core.Mq.Stream.Reader` (`reference` без живого брокера его не поднимает). Список
  подписчиков одна функция — `subscribers/0`: её же зовёт `Core.Outbox.Test.drain/2` в check и
  тестах, поэтому тест проверяет тех подписчиков, что работают в проде.
  """

  use Supervisor

  require Logger

  alias Core.PubSub.MqSubscriberReliable
  alias Project.Domain.Orders.Order.Reaction.Subscriber

  @config_schema [
    enabled: [type: :boolean, required: true, doc: "Тумблер компонента."],
    context_factory: [
      type: {:fun, 0},
      required: true,
      doc: "Фабрика `Core.Context` подписчика: usecase получает актора от приложения."
    ]
  ]
  @config NimbleOptions.new!(@config_schema)

  @doc """
  Старт корня компонента; `:ignore` — компонент отключён.

  ## Конфигурация

  `config :project, Project.Domain.Orders.Order.Reaction.Supervisor` из `config/runtime.exs`:

  #{Core.Options.docs(@config_schema)}
  """
  @spec start_link([]) :: Supervisor.on_start()

  def start_link([]) do
    config = config()

    if Keyword.fetch!(config, :enabled) do
      Logger.info("order-reaction: реакция на order.placed запущена")
      Supervisor.start_link(__MODULE__, config, name: __MODULE__)
    else
      Logger.info("order-reaction: реакция на order.placed отключена")
      :ignore
    end
  end

  @doc "Подписчики компонента в форме `Core.PubSub.MqSubscriberReliable`."
  @spec subscribers() :: [keyword()]

  def subscribers, do: [Subscriber.opts()]

  @doc "Опции дерева подписчиков; их же принимает `Core.PubSub.MqSubscriberReliable.Supervisor.watch_list/1`."
  @spec opts() :: keyword()

  def opts, do: tree_opts(config())

  @doc "Имя процесса дерева подписчиков под корнем."
  @spec tree_name() :: GenServer.name()

  def tree_name, do: Module.concat(__MODULE__, Tree)

  @doc "Процессы компонента под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: MqSubscriberReliable.Supervisor.watch_list(opts())

  @doc "Читатели RabbitMQ Stream дерева реакции."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: MqSubscriberReliable.Supervisor.stream_readers(opts())

  @doc "Читатели Kafka дерева реакции."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: MqSubscriberReliable.Supervisor.kafka_readers(opts())

  @doc "DLQ-читатели дерева реакции."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: MqSubscriberReliable.Supervisor.dlq_readers(opts())

  @impl true
  def init(config) do
    Supervisor.init([{MqSubscriberReliable.Supervisor, tree_opts(config)}], strategy: :one_for_one)
  end

  # ---

  defp tree_opts(config) do
    [
      enabled: Keyword.fetch!(config, :enabled),
      component: "order-reaction",
      name: tree_name(),
      topics: Enum.map(subscribers(), &[reader: reader(&1), subscriber: subscriber(&1, config)])
    ]
  end

  defp subscriber(opts, config), do: Keyword.put_new(opts, :context_factory, Keyword.fetch!(config, :context_factory))

  defp reader(subscriber) do
    {Core.Mq.Stream.Reader,
     topic: subscriber[:topic], subscriber_name: "order-reaction", name: Module.concat(__MODULE__, Reader)}
  end

  defp config do
    :project
    |> Application.fetch_env!(__MODULE__)
    |> Core.Options.validate!(@config, "config :project, #{inspect(__MODULE__)}")
  end
end
