defmodule ProjectIngest.Dlq.Supervisor do
  @moduledoc """
  Корень компонента перечитывания Postgres DLQ входа: `Core.Mq.Dlq.Reader` под тем же обработчиком,
  что у исходного топика.

  Отдельный корень, а не дерево источника: DLQ лежит в таблице `mq_dlq`, и читатель
  перечитывания стоит на топике источника с тем же `subscriber_name:`, которым писал
  `ProjectIngest.Source.DlqWriter`. Свой `dlq_writer` нужен для повторного отказа: перечитанное
  и снова отклонённое сообщение возвращается в ту же таблицу новой строкой `dead`.

  Дерево включается независимо от источника: возвращённые записи можно разобрать и при
  остановленном чтении внешней системы.

  Репозиторий (`repo:`) приходит опцией компонента из конфигурации: вход не ссылается на
  `Project.Infra` (`docs/rules/app/10-architecture.md`, «Публичность модулей и границы контекстов»).
  """

  use Supervisor

  require Logger

  alias Core.PubSub.MqSubscriberReliable
  alias ProjectIngest.Dlq.Subscriber
  alias ProjectIngest.Source

  @component "ingest-dlq"

  @config_schema [
    enabled: [type: :boolean, required: true, doc: "Тумблер компонента."],
    repo: [
      type: :atom,
      required: true,
      doc: "Репозиторий Postgres DLQ; граница входа получает его опцией, а не литералом."
    ],
    context_factory: [
      type: {:fun, 0},
      required: true,
      doc: "Фабрика `Core.Context` подписчика: usecase получает актора от приложения."
    ],
    poll_interval_ms: [
      type: :pos_integer,
      default: 1_000,
      doc: "Период опроса DLQ-читателя, мс: `requeued`-записи появляются командой оператора."
    ]
  ]
  @config NimbleOptions.new!(@config_schema)

  @doc """
  Старт корня компонента; `:ignore` — компонент отключён.

  ## Конфигурация

  `config :project, ProjectIngest.Dlq.Supervisor` из `config/runtime.exs`:

  #{Core.Options.docs(@config_schema)}
  """
  @spec start_link([]) :: Supervisor.on_start()

  def start_link([]) do
    config = config()

    if Keyword.fetch!(config, :enabled) do
      Logger.info("ingest-dlq: перечитывание Postgres DLQ запущено")
      Supervisor.start_link(__MODULE__, config, name: __MODULE__)
    else
      Logger.info("ingest-dlq: перечитывание Postgres DLQ отключено")
      :ignore
    end
  end

  @doc "Опции дерева перечитывания; их же принимают списки наблюдения и провайдеры метрик."
  @spec opts() :: keyword()

  def opts, do: tree_opts(config())

  @doc "Процессы дерева под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: MqSubscriberReliable.Supervisor.watch_list(opts())

  @doc "DLQ-читатели дерева перечитывания."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: MqSubscriberReliable.Supervisor.dlq_readers(opts())

  @doc "Имя процесса дерева перечитывания под корнем."
  @spec tree_name() :: GenServer.name()

  def tree_name, do: Module.concat(__MODULE__, Tree)

  @doc "Handle читателя `Core.Mq.Dlq.Reader`."
  @spec reader_name() :: GenServer.name()

  def reader_name, do: Module.concat(__MODULE__, Reader)

  @doc "Имя процесса-подписчика перечитывания."
  @spec subscriber_name() :: GenServer.name()

  def subscriber_name, do: Subscriber

  @doc "Имя DLQ-writer'а повторного отказа."
  @spec rewriter_name() :: GenServer.name()

  def rewriter_name, do: Module.concat(__MODULE__, Rewriter)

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
         repo: Keyword.fetch!(config, :repo),
         subscriber_name: Source.Subscriber.subscriber_name(),
         name: rewriter_name()},
      topics: [[reader: reader(config), subscriber: subscriber(config)]]
    ]
  end

  defp reader(config) do
    {Core.Mq.Dlq.Reader,
     repo: Keyword.fetch!(config, :repo),
     topic: Core.Mq.Topic.new!(Source.Subscriber.topic()),
     subscriber_name: Source.Subscriber.subscriber_name(),
     name: reader_name()}
  end

  # Usecase контекста получает актора от фабрики приложения, а не собирает контекст на месте.
  defp subscriber(config) do
    Subscriber.opts()
    |> Keyword.put_new(:context_factory, Keyword.fetch!(config, :context_factory))
    |> Keyword.put(:poll_interval_ms, Keyword.fetch!(config, :poll_interval_ms))
  end

  defp config do
    :project
    |> Application.fetch_env!(__MODULE__)
    |> Core.Options.validate!(@config, "config :project, #{inspect(__MODULE__)}")
  end
end
