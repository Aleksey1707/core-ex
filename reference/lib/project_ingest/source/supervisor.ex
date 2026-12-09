defmodule ProjectIngest.Source.Supervisor do
  @moduledoc """
  Компонент источника внешней системы: дерево подписчиков топика `ingest.orders` и дерево
  перечитывания его Postgres DLQ.

  Читатель выбирается конфигурацией `reader:`: в check и тестах — fake-читатель
  `ProjectTest.SourceReader`, в tagged-окружениях (`MIX_ENV=stream`/`kafka`) — живой
  `Core.Mq.Stream.Reader`/`Core.Mq.Kafka.Reader`; в prod-конфиге компонент выключен. Список
  подписчиков — одна функция `subscribers/0`: её же зовут check и тесты, поэтому проверяется тот
  обработчик, что работает в проде.

  DLQ-читатели и их подписчик живут в отдельном дереве `ProjectIngest.Dlq.Supervisor`: топик в
  нём не повторяется, а читатель перечитывания стоит на том же топике источника. Оба дерева
  идут детьми компонента, и списки наблюдения/метрик склеены здесь же: у границы входа один
  Postgres DLQ.

  Репозиторий DLQ (`repo:`) приходит опцией компонента из конфигурации: граница входа не
  ссылается на `Project.Infra` (`docs/rules/app/10-architecture.md`, «Boundary»).
  """

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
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
      dlq_writer:
        {Core.Mq.Dlq.Writer, repo: repo(), subscriber_name: Subscriber.subscriber_name(), name: dlq_writer_name()},
      topics: Enum.map(subscribers(), &[reader: reader(&1), subscriber: subscriber(&1)])
    ]
  end

  @doc "Дети корня приложения: выключенный компонент не занимает процессов."
  @spec children() :: [Supervisor.child_spec() | {module(), term()}]

  def children do
    source_children() ++ DlqSupervisor.children()
  end

  @doc "Процессы компонента под наблюдением; у выключенных деревьев элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: SubscriberSupervisor.watch_list(opts()) ++ DlqSupervisor.watch_list()

  @doc "Читатели RabbitMQ Stream среди дерева источника."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: SubscriberSupervisor.stream_readers(opts())

  @doc "Читатели Kafka среди дерева источника."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: SubscriberSupervisor.kafka_readers(opts())

  @doc "DLQ-читатели источника и дерева перечитывания."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: SubscriberSupervisor.dlq_readers(opts()) ++ DlqSupervisor.dlq_readers()

  @doc "Handle читателя топика: в check и тестах — очередь fake-читателя."
  @spec reader_name() :: GenServer.name()

  def reader_name, do: Module.concat(__MODULE__, Reader)

  @doc "Имя процесса DLQ-writer'а источника."
  @spec dlq_writer_name() :: GenServer.name()

  def dlq_writer_name, do: Module.concat(__MODULE__, DlqWriter)

  # ---

  defp source_children do
    if enabled?(), do: [{SubscriberSupervisor, opts()}], else: []
  end

  defp reader(subscriber) do
    {module, extra} = config(:reader, {@fallback_reader, []})

    required = [
      name: reader_name(),
      topic: Core.Mq.Topic.new!(subscriber[:topic]),
      subscriber_name: Subscriber.subscriber_name()
    ]

    {module, Keyword.merge(extra, required)}
  end

  # Usecase контекста получает актора от фабрики приложения, а не собирает контекст на месте.
  defp subscriber(opts), do: Keyword.put_new(opts, :context_factory, config(:context_factory, &Core.Context.new/0))

  defp repo, do: Keyword.fetch!(env(), :repo)

  defp enabled?, do: Keyword.get(env(), :enabled, false)

  defp config(key, default), do: Keyword.get(env(), key, default)

  defp env, do: :project_app |> Application.get_env(__MODULE__, [])
end
