defmodule ProjectApp.Application do
  @moduledoc """
  Дерево процессов reference-приложения.

  Проверки конфигурации идут до детей; выключенные подсистемы (`Core.Outbox.Supervisor`,
  `Core.Es.Projection.Supervisor`, процессы агрегатов) остаются элементами дерева, потому что их
  `watch_list/0` и отметка старта (`await: :inline`, режим `enabled: false` процесса) нужны
  и при `enabled: false`.

  Брокер tagged-прогона (`:stream`/`:kafka`) поднимается перед `ProjectIngest.Source.Supervisor`:
  читатель источника ссылается на соединение Stream или клиента `:brod`. В обычной сборке
  (`:check`/`:test`) `broker: nil`, optional-клиенты не собраны и детей брокера нет.
  """

  use Application

  alias Core.Es.Projection.Supervisor, as: ProjectionSupervisor
  alias Core.Outbox.Supervisor, as: OutboxSupervisor

  @impl true
  def start(_type, _args) do
    Core.Config.validate!()
    Project.Authz.validate!()

    children =
      [
        ProjectApp.PromEx,
        Project.Infra.DAO,
        {OutboxSupervisor, outbox_opts()},
        {ProjectionSupervisor, projection_opts()}
      ] ++
        Enum.map(processes(), &{&1, process_opts(&1)}) ++
        Enum.flat_map(contexts(), & &1.children()) ++
        broker_children() ++
        [{ProjectIngest.Source.Supervisor, []}, {ProjectIngest.Dlq.Supervisor, []}]

    Supervisor.start_link(children, strategy: :one_for_one, name: ProjectApp.Supervisor)
  end

  @doc "Опции дерева outbox; их же принимает `Core.Outbox.Supervisor.watch_list/1`."
  @spec outbox_opts() :: keyword()

  def outbox_opts do
    :project
    |> Application.get_env(OutboxSupervisor, [])
    |> Keyword.put(:context_factory, &Project.ContextFactory.system/0)
  end

  @doc "Опции дерева проекций; список проекций склеен из объявлений контекстов."
  @spec projection_opts() :: keyword()

  def projection_opts do
    :project
    |> Application.get_env(ProjectionSupervisor, [])
    |> Keyword.put(:projections, Enum.flat_map(contexts(), & &1.projections()))
  end

  @doc "Модули процессов агрегатов всех контекстов."
  @spec processes() :: [module()]

  def processes, do: Enum.flat_map(contexts(), & &1.processes())

  @doc "Опции процесса агрегата; `enabled:` приходит из конфигурации приложения."
  @spec process_opts(module()) :: keyword()

  def process_opts(process) when is_atom(process) do
    :project |> Application.get_env(process, []) |> Keyword.put_new(:enabled, false)
  end

  @doc """
  Процессы под наблюдением плагина `Core.Workers.PromEx`.

  Выключенные подсистемы и контексты не дают элементов: `up=0` для несуществующего процесса
  был бы ложной тревогой.
  """
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list do
    prom_ex() ++
      OutboxSupervisor.watch_list(outbox_opts()) ++
      ProjectionSupervisor.watch_list(projection_opts()) ++
      Enum.flat_map(contexts(), & &1.watch_list()) ++
      ProjectIngest.Source.Supervisor.watch_list() ++
      ProjectIngest.Dlq.Supervisor.watch_list()
  end

  @doc "Брокер tagged-прогона из конфигурации; `nil` — соединение и клиент не поднимаются."
  @spec broker() :: :rabbit_stream | :kafka | nil

  def broker, do: Application.get_env(:project, :broker)

  @doc "Endpoints клиента `:brod` tagged-прогона Kafka."
  @spec kafka_endpoints() :: [{charlist(), pos_integer()}]

  def kafka_endpoints, do: Application.fetch_env!(:project, :kafka_endpoints)

  @doc "Id клиента `:brod` tagged-прогона Kafka."
  @spec kafka_client() :: atom()

  def kafka_client, do: Application.fetch_env!(:project, :kafka_client)

  # ---

  defp prom_ex do
    if ProjectApp.PromEx.enabled?(), do: [%{component: "prom_ex", name: ProjectApp.PromEx}], else: []
  end

  defp broker_children do
    case broker() do
      nil -> []
      :rabbit_stream -> [stream_connection_child()]
      :kafka -> [kafka_client_child()]
    end
  end

  defp stream_connection_child do
    if Code.ensure_loaded?(Core.Mq.Stream.Connection) do
      {Core.Mq.Stream.Connection, stream_connection_opts()}
    else
      raise "MIX_ENV=stream: optional-клиент :rabbitmq_stream не собран"
    end
  end

  defp kafka_client_child do
    if Code.ensure_loaded?(:brod) do
      %{
        id: kafka_client(),
        start: {:brod, :start_link_client, [kafka_endpoints(), kafka_client(), [auto_start_producers: true]]}
      }
    else
      raise "MIX_ENV=kafka: optional-клиент :brod не собран"
    end
  end

  defp stream_connection_opts do
    {lazy, credentials} = :core |> Application.fetch_env!(Core.Mq.Stream) |> Keyword.pop(:lazy, false)

    credentials
    |> Core.Mq.Stream.Credentials.new()
    |> Core.Mq.Stream.Credentials.to_connection_opts()
    |> Keyword.put(:lazy, lazy)
  end

  defp contexts, do: ProjectApp.contexts()
end
