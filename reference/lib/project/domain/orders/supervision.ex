defmodule Project.Domain.Orders.Supervision do
  @moduledoc "Объявления контекста заказов для корня приложения."

  alias Core.Cache.ReadRepo.Supervisor, as: CacheSupervisor
  alias Project.Domain.Orders.Index
  alias Project.Domain.Orders.Order

  @doc "Модули проекций."
  @spec projections() :: [module()]

  def projections, do: [Order.Projection, Index.Projection]

  @doc "Модули процессов агрегатов."
  @spec processes() :: [module()]

  def processes, do: [Order.Process]

  @doc "Корни компонентов контекста в порядке старта: кеш read-модели раньше прочих."
  @spec children() :: [Supervisor.child_spec() | module() | {module(), term()}]

  def children, do: [{CacheSupervisor, cache_opts()}, {Order.Reaction.Supervisor, []}]

  @doc "Опции дерева кеша read-модели; их же принимают его списки наблюдения и метрик."
  @spec cache_opts() :: keyword()

  def cache_opts, do: Application.fetch_env!(:project, CacheSupervisor)

  @doc "Процессы контекста под наблюдением: кеш, процесс агрегата и дерево реакции."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list,
    do:
      CacheSupervisor.watch_list(cache_opts()) ++
        Order.Process.watch_list(process_opts()) ++ Order.Reaction.Supervisor.watch_list()

  @doc "Читатели RabbitMQ Stream деревьев подписчиков и инвалидатора контекста."
  @spec stream_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def stream_readers, do: Order.Reaction.Supervisor.stream_readers() ++ CacheSupervisor.stream_readers(cache_opts())

  @doc "Читатели Kafka деревьев подписчиков контекста."
  @spec kafka_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def kafka_readers, do: Order.Reaction.Supervisor.kafka_readers()

  @doc "DLQ-читатели деревьев подписчиков контекста."
  @spec dlq_readers() :: [%{component: String.t(), name: GenServer.name()}]

  def dlq_readers, do: Order.Reaction.Supervisor.dlq_readers()

  @doc "Имена Cachex кешей контекста под наблюдением; у выключенного дерева кеша — пусто."
  @spec caches() :: [atom()]

  def caches do
    if Keyword.fetch!(cache_opts(), :enabled), do: [Index.ReadRepo.Cached.cache()], else: []
  end

  # ---

  defp process_opts, do: :project |> Application.get_env(Order.Process, []) |> Keyword.put_new(:enabled, false)
end
