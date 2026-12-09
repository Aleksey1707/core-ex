defmodule ProjectIngest.Dlq.Supervisor do
  @moduledoc """
  Дерево перечитывания Postgres DLQ входа: `Core.Mq.Dlq.Reader` под тем же обработчиком, что у
  исходного топика.

  Отдельное дерево, а не топик источника: DLQ лежит в таблице `mq_dlq`, и читатель
  перечитывания стоит на топике источника с тем же `subscriber_name:`, которым писал
  `ProjectIngest.Source.DlqWriter`. Свой `dlq_writer` нужен для повторного отказа: перечитанное
  и снова отклонённое сообщение возвращается в ту же таблицу новой строкой `dead`.

  Дерево включается независимо от источника: возвращённые записи можно разобрать и при
  остановленном чтении внешней системы.

  Репозиторий (`repo:`) приходит опцией компонента из конфигурации: граница входа не ссылается
  на `Project.Infra` (`docs/rules/app/10-architecture.md`, «Boundary»).
  """

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Dlq.Subscriber
  alias ProjectIngest.Source.Subscriber, as: SourceSubscriber

  @component "ingest-dlq"

  @doc "Опции дерева перечитывания; их же принимают списки наблюдения и провайдеры метрик."
  @spec opts() :: keyword()

  def opts do
    [
      enabled: enabled?(),
      component: @component,
      name: __MODULE__,
      dlq_writer:
        {Core.Mq.Dlq.Writer, repo: repo(), subscriber_name: SourceSubscriber.subscriber_name(), name: rewriter_name()},
      topics: [[reader: reader(), subscriber: subscriber()]]
    ]
  end

  @doc "Дети корня приложения: выключенное дерево не занимает процессов."
  @spec children() :: [Supervisor.child_spec() | {module(), term()}]

  def children do
    if enabled?(), do: [{SubscriberSupervisor, opts()}], else: []
  end

  @doc "Процессы дерева под наблюдением; у выключенного дерева элементов нет."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: SubscriberSupervisor.watch_list(opts())

  @doc "DLQ-читатели дерева перечитывания."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: SubscriberSupervisor.dlq_readers(opts())

  @doc "Handle читателя `Core.Mq.Dlq.Reader`."
  @spec reader_name() :: GenServer.name()

  def reader_name, do: Module.concat(__MODULE__, Reader)

  @doc "Имя процесса-подписчика перечитывания."
  @spec subscriber_name() :: GenServer.name()

  def subscriber_name, do: Subscriber

  @doc "Имя DLQ-writer'а повторного отказа."
  @spec rewriter_name() :: GenServer.name()

  def rewriter_name, do: Module.concat(__MODULE__, Rewriter)

  # ---

  defp reader do
    {Core.Mq.Dlq.Reader,
     repo: repo(),
     topic: Core.Mq.Topic.new!(SourceSubscriber.topic()),
     subscriber_name: SourceSubscriber.subscriber_name(),
     name: reader_name()}
  end

  # Usecase контекста получает актора от фабрики приложения, а не собирает контекст на месте.
  # `poll_interval_ms` из конфигурации — тестовый overlay: тест гоняет цикл явным `run_once/1`,
  # и фоновый опрос не должен забирать возвращённую запись раньше проверки.
  defp subscriber do
    opts = Keyword.put_new(Subscriber.opts(), :context_factory, config(:context_factory, &Core.Context.new/0))

    case config(:poll_interval_ms, nil) do
      nil -> opts
      interval -> Keyword.put(opts, :poll_interval_ms, interval)
    end
  end

  defp repo, do: Keyword.fetch!(env(), :repo)

  defp enabled?, do: Keyword.get(env(), :enabled, false)

  defp config(key, default), do: Keyword.get(env(), key, default)

  defp env, do: :project_app |> Application.get_env(__MODULE__, [])
end
