defmodule ProjectIngest.Source.Supervisor do
  @moduledoc """
  Корень компонента источника внешней системы: дерево подписчиков топика `ingest.orders`.

  Читатель выбирается конфигурацией `reader:`: в check и тестах — fake-читатель
  `ProjectTest.SourceReader`, в tagged-окружениях (`MIX_ENV=stream`/`kafka`) — живой
  `Core.Mq.Stream.Reader`/`Core.Mq.Kafka.Reader`; в prod-конфиге компонент выключен. Список
  подписчиков — одна функция `subscribers/0`: её же зовут check и тесты, поэтому проверяется тот
  обработчик, что работает в проде.

  Дерево перечитывания Postgres DLQ — отдельный корень `ProjectIngest.Dlq.Supervisor`: у него
  свой тумблер, свои списки наблюдения и метрик. У границы входа один Postgres DLQ.

  Репозиторий DLQ (`repo:`) приходит опцией компонента из конфигурации: вход не ссылается на
  `Project.Infra` (`docs/rules/app/10-architecture.md`, «Публичность модулей и границы контекстов»).
  """

  use Supervisor

  require Logger

  alias Core.PubSub.MqSubscriberReliable
  alias ProjectIngest.Source.Subscriber

  @component "ingest"

  @config_schema [
    enabled: [type: :boolean, required: true, doc: "Тумблер компонента."],
    repo: [
      type: :atom,
      required: true,
      doc: "Репозиторий Postgres DLQ; граница входа получает его опцией, а не литералом."
    ],
    reader: [
      type: :mod_arg,
      default: {Core.Mq.Stream.Reader, []},
      doc: "Читатель топика: `{модуль, опции}` (fake-читатель или адаптер брокера)."
    ],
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

  `config :project, ProjectIngest.Source.Supervisor` из `config/runtime.exs`:

  #{Core.Options.docs(@config_schema)}
  """
  @spec start_link([]) :: Supervisor.on_start()

  def start_link([]) do
    config = config()

    if Keyword.fetch!(config, :enabled) do
      Logger.info("ingest: источник внешней системы запущен")
      Supervisor.start_link(__MODULE__, config, name: __MODULE__)
    else
      Logger.info("ingest: источник внешней системы отключён")
      :ignore
    end
  end

  @doc "Подписчики компонента в форме `Core.PubSub.MqSubscriberReliable`."
  @spec subscribers() :: [keyword()]

  def subscribers, do: [Subscriber.opts()]

  @doc "Опции дерева подписчиков; их же принимают списки наблюдения и провайдеры метрик."
  @spec opts() :: keyword()

  def opts, do: tree_opts(config())

  @doc "Процессы компонента под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: MqSubscriberReliable.Supervisor.watch_list(opts())

  @doc "Читатели RabbitMQ Stream среди дерева источника."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: MqSubscriberReliable.Supervisor.stream_readers(opts())

  @doc "Читатели Kafka среди дерева источника."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: MqSubscriberReliable.Supervisor.kafka_readers(opts())

  @doc "DLQ-читатели дерева источника."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: MqSubscriberReliable.Supervisor.dlq_readers(opts())

  @doc "Имя процесса дерева подписчиков под корнем."
  @spec tree_name() :: GenServer.name()

  def tree_name, do: Module.concat(__MODULE__, Tree)

  @doc "Handle читателя топика: в check и тестах — очередь fake-читателя."
  @spec reader_name() :: GenServer.name()

  def reader_name, do: Module.concat(__MODULE__, Reader)

  @doc "Имя процесса DLQ-writer'а источника."
  @spec dlq_writer_name() :: GenServer.name()

  def dlq_writer_name, do: Module.concat(__MODULE__, DlqWriter)

  @impl true
  def init(config) do
    Supervisor.init([{MqSubscriberReliable.Supervisor, tree_opts(config)}], strategy: :one_for_one)
  end

  # ---

  defp tree_opts(config) do
    [
      enabled: Keyword.fetch!(config, :enabled),
      component: @component,
      name: tree_name(),
      dlq_writer:
        {Core.Mq.Dlq.Writer,
         repo: Keyword.fetch!(config, :repo), subscriber_name: Subscriber.subscriber_name(), name: dlq_writer_name()},
      topics: Enum.map(subscribers(), &[reader: reader(&1, config), subscriber: subscriber(&1, config)])
    ]
  end

  defp reader(subscriber, config) do
    {module, extra} = Keyword.fetch!(config, :reader)

    required = [
      name: reader_name(),
      topic: Core.Mq.Topic.new!(subscriber[:topic]),
      subscriber_name: Subscriber.subscriber_name()
    ]

    {module, Keyword.merge(extra, required)}
  end

  # Usecase контекста получает актора от фабрики приложения, а не собирает контекст на месте.
  defp subscriber(opts, config), do: Keyword.put_new(opts, :context_factory, Keyword.fetch!(config, :context_factory))

  defp config do
    :project
    |> Application.fetch_env!(__MODULE__)
    |> Core.Options.validate!(@config, "config :project, #{inspect(__MODULE__)}")
  end
end
