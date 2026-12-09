defmodule ProjectIngest.Source.Supervisor do
  @moduledoc """
  Компонент источника внешней системы: дерево подписчиков топика `ingest.orders`.

  Читатель выбирается конфигурацией `reader:`: в check и тестах — fake-читатель
  `ProjectTest.SourceReader`, в tagged-окружениях (`MIX_ENV=stream`/`kafka`) — живой
  `Core.Mq.Stream.Reader`/`Core.Mq.Kafka.Reader`; в prod-конфиге компонент выключен. Список
  подписчиков — одна функция `subscribers/0`: её же зовут check и тесты, поэтому проверяется тот
  обработчик, что работает в проде. DLQ-читатели появятся вместе с Postgres DLQ (11); место
  объявлено `dlq_readers/0`.
  """

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Source.Subscriber

  @component "ingest"
  @fallback_reader Core.Mq.Stream.Reader

  @doc "Подписчики компонента в форме `Core.PubSub.MqSubscriberReliable`."
  @spec subscribers() :: [keyword()]

  def subscribers, do: [Subscriber.opts()]

  @doc "Опции дерева подписчиков; их же принимают списки наблюдения и провайдеры метрик."
  @spec opts() :: keyword()

  def opts do
    [
      enabled: enabled?(),
      component: @component,
      name: __MODULE__,
      topics: Enum.map(subscribers(), &[reader: reader(&1), subscriber: subscriber(&1)])
    ]
  end

  @doc "Дети корня приложения: выключенный компонент не занимает процессов."
  @spec children() :: [Supervisor.child_spec() | {module(), term()}]

  def children do
    if enabled?(), do: [{SubscriberSupervisor, opts()}], else: []
  end

  @doc "Процессы компонента под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: SubscriberSupervisor.watch_list(opts())

  @doc "Читатели RabbitMQ Stream среди дерева."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: SubscriberSupervisor.stream_readers(opts())

  @doc "Читатели Kafka среди дерева."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: SubscriberSupervisor.kafka_readers(opts())

  @doc "DLQ-читатели дерева (появятся в 11)."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: SubscriberSupervisor.dlq_readers(opts())

  @doc "Handle читателя топика: в check и тестах — очередь fake-читателя."
  @spec reader_name() :: GenServer.name()

  def reader_name, do: Module.concat(__MODULE__, Reader)

  # ---

  defp reader(subscriber) do
    {module, extra} = config(:reader, {@fallback_reader, []})

    required = [
      name: reader_name(),
      topic: Core.Mq.Topic.new!(subscriber[:topic]),
      subscriber_name: Core.Mq.SubscriberName.new!(@component)
    ]

    {module, Keyword.merge(extra, required)}
  end

  # Usecase контекста получает актора от фабрики приложения, а не собирает контекст на месте.
  defp subscriber(opts), do: Keyword.put_new(opts, :context_factory, config(:context_factory, &Core.Context.new/0))

  defp enabled?, do: Keyword.get(env(), :enabled, false)

  defp config(key, default), do: Keyword.get(env(), key, default)

  defp env, do: :project_app |> Application.get_env(__MODULE__, [])
end
