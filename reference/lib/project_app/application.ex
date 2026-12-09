defmodule ProjectApp.Application do
  @moduledoc """
  Дерево процессов reference-приложения.

  Проверки конфигурации идут до детей; выключенные подсистемы (`Core.Outbox.Supervisor`,
  `Core.Es.Projection.Supervisor`, процессы агрегатов) остаются элементами дерева, потому что их
  `watch_list/0` и отметка старта (`await: :inline`, режим `enabled: false` процесса) нужны
  и при `enabled: false`.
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
        ProjectIngest.Source.Supervisor.children()

    Supervisor.start_link(children, strategy: :one_for_one, name: ProjectApp.Supervisor)
  end

  @doc "Опции дерева outbox; их же принимает `Core.Outbox.Supervisor.watch_list/1`."
  @spec outbox_opts() :: keyword()

  def outbox_opts do
    :project_app
    |> Application.get_env(OutboxSupervisor, [])
    |> Keyword.put(:context_factory, &ProjectApp.ContextFactory.system/0)
  end

  @doc "Опции дерева проекций; список проекций склеен из объявлений контекстов."
  @spec projection_opts() :: keyword()

  def projection_opts do
    :project_app
    |> Application.get_env(ProjectionSupervisor, [])
    |> Keyword.put(:projections, Enum.flat_map(contexts(), & &1.projections()))
  end

  @doc "Модули процессов агрегатов всех контекстов."
  @spec processes() :: [module()]

  def processes, do: Enum.flat_map(contexts(), & &1.processes())

  @doc "Опции процесса агрегата; `enabled:` приходит из конфигурации приложения."
  @spec process_opts(module()) :: keyword()

  def process_opts(process) when is_atom(process) do
    :project_app |> Application.get_env(process, []) |> Keyword.put_new(:enabled, false)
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
      ProjectIngest.Source.Supervisor.watch_list()
  end

  # ---

  defp prom_ex do
    if ProjectApp.PromEx.enabled?(), do: [%{component: "prom_ex", name: ProjectApp.PromEx}], else: []
  end

  defp contexts, do: ProjectApp.contexts()
end
