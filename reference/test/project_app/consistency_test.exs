defmodule ProjectApp.ConsistencyTest do
  @moduledoc """
  Согласованность собранного приложения: дерево процессов, списки наблюдения, провайдеры
  метрик и списки тестовых подписчиков — под текущей конфигурацией overlay.

  Деревья ради чистых списков не поднимаются: `watch_list/0` корня и опции его дерева — функции
  конфигурации, их результат сверяется с тем же тумблером, что и старт.
  """

  use ProjectTest.DataCase,
    async: false

  alias Core.Es.Projection
  alias Core.Outbox
  alias Core.PubSub.MqSubscriberReliable
  alias Project.Domain.Orders.Index
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Reaction
  alias ProjectIngest.Dlq
  alias ProjectIngest.Source

  @key_children [
    ProjectApp.PromEx,
    Project.Infra.DAO,
    Outbox.Supervisor,
    Projection.Supervisor,
    Order.Process,
    Index.Cache,
    Reaction.Supervisor,
    Source.Supervisor,
    Dlq.Supervisor
  ]

  @outbox_enabled [
    enabled: true,
    cluster_query: nil,
    connection: {Core.Mq.Stream.Connection, name: ProjectApp.Outbox.Connection},
    pollers: [
      [
        name: ProjectApp.Outbox.Poller,
        label: "stream",
        writer: {Core.Mq.Stream.Writer, name: ProjectApp.Outbox.Writer}
      ]
    ],
    poll_interval_ms: 1_000,
    idle_min_ms: 50,
    batch_size: 100,
    lock_duration_seconds: 30,
    max_attempts: 10,
    published_ttl_seconds: 604_800,
    cleaner_interval_ms: 3_600_000
  ]

  test "дерево: относительный порядок ключевых детей и тумблеры корней" do
    children = started_children()
    ids = Enum.map(children, &elem(&1, 0))

    indexes =
      @key_children
      |> Enum.filter(&(&1 in ids))
      |> Enum.map(&Enum.find_index(ids, fn child -> child == &1 end))

    assert indexes == Enum.sort(indexes), "порядок ключевых детей нарушен: #{inspect(ids)}"

    for {child, state} <- expected_children() do
      assert child in ids, "корень #{inspect(child)} не объявлен ребёнком ProjectApp.Supervisor"

      case state do
        :running -> assert running?(children, child), "процесс #{inspect(child)} не запущен по тумблеру"
        :ignored -> refute running?(children, child), "выключенный компонент оставил процесс: #{inspect(child)}"
      end
    end
  end

  test "overlay: await :inline, выключенные очередь и процесс заказа" do
    projection = Application.fetch_env!(:project, Projection.Supervisor)
    outbox = Application.fetch_env!(:project, Outbox.Supervisor)

    assert projection[:await] == :inline, "overlay проекций ожидает :poll, а сценарий — :inline"
    assert ProjectApp.Application.projection_opts()[:await] == :inline
    refute outbox[:enabled], "overlay очереди outbox включён"
    refute ProjectApp.Application.outbox_opts()[:enabled]
    refute ProjectApp.Application.process_opts(Order.Process)[:enabled], "overlay процесса Order.Process включён"
  end

  test "watch_list overlay: только запущенные процессы и уникальные метки" do
    watch = ProjectApp.Application.watch_list()

    assert Enum.any?(watch, &(&1.name == ProjectApp.PromEx)) == ProjectApp.PromEx.enabled?(),
           "PromEx в watch_list расходится с тумблером старта"

    ingest = Source.Supervisor.watch_list() ++ Dlq.Supervisor.watch_list()
    cache = Core.Cache.ReadRepo.Supervisor.watch_list(Project.Domain.Orders.Supervision.cache_opts())

    expected =
      if ProjectApp.PromEx.enabled?(),
        do: [%{component: "prom_ex", name: ProjectApp.PromEx}] ++ cache ++ ingest,
        else: cache ++ ingest

    assert watch == expected, "watch_list overlay разошёлся с включёнными компонентами"
    assert_names_registered!(watch)
    assert_unique_components!(watch)
    assert_unique_names!(watch)
  end

  test "выключенные деревья не дают элементов, включённые дают полный список" do
    assert Outbox.Supervisor.watch_list(ProjectApp.Application.outbox_opts()) == []
    assert Projection.Supervisor.watch_list(ProjectApp.Application.projection_opts()) == []
    assert Order.Process.watch_list(ProjectApp.Application.process_opts(Order.Process)) == []
    assert Reaction.Supervisor.watch_list() == []
    assert Reaction.Supervisor.start_link([]) == :ignore

    restore_config!(Outbox.Supervisor)
    Application.put_env(:project, Outbox.Supervisor, @outbox_enabled)

    outbox = Outbox.Supervisor.watch_list(ProjectApp.Application.outbox_opts())

    assert Enum.map(outbox, & &1.component) == [
             "outbox_connection",
             "outbox_writer:stream",
             "outbox_poller:stream",
             "outbox_cleaner"
           ]

    assert_unique_components!(outbox)

    restore_config!(Projection.Supervisor)
    Application.put_env(:project, Projection.Supervisor, enabled: true, await: :poll)

    assert Projection.Supervisor.watch_list(ProjectApp.Application.projection_opts()) == [
             %{component: "es_projection:order_list", name: Order.Projection},
             %{component: "es_projection:order_index", name: Index.Projection}
           ]

    restore_config!(Order.Process)
    Application.put_env(:project, Order.Process, enabled: true)

    assert Order.Process.watch_list(ProjectApp.Application.process_opts(Order.Process)) == [
             %{component: "es_aggregate_process:order", name: Order.Process}
           ]

    restore_config!(Reaction.Supervisor)

    Application.put_env(
      :project,
      Reaction.Supervisor,
      Keyword.put(Application.get_env(:project, Reaction.Supervisor), :enabled, true)
    )

    assert Reaction.Supervisor.opts()[:enabled] == true
    assert [%{component: "mq_reader:order-reaction:orders"}] = Reaction.Supervisor.stream_readers()
    assert Reaction.Supervisor.kafka_readers() == []
    assert Reaction.Supervisor.dlq_readers() == []

    watch = Reaction.Supervisor.watch_list()

    assert Enum.any?(watch, &(&1.component == "mq_subscriber:order-reaction:orders"))
    assert_unique_components!(watch)
  end

  test "дерево источника: подписчики, читатели и перечитывание DLQ — списки дерева" do
    assert Source.Supervisor.subscribers() == [ProjectIngest.Source.Subscriber.opts()]

    assert [subscriber] = Source.Supervisor.subscribers()
    assert [topic] = Source.Supervisor.opts()[:topics]
    tree_subscriber = topic[:subscriber]

    assert Keyword.delete(tree_subscriber, :context_factory) == subscriber

    assert {Core.Mq.Dlq.Writer, writer} = Source.Supervisor.opts()[:dlq_writer]
    assert writer[:repo] == Project.Infra.DAO
    assert writer[:subscriber_name] == ProjectIngest.Source.Subscriber.subscriber_name()
    assert writer[:name] == Source.Supervisor.dlq_writer_name()

    assert Source.Supervisor.stream_readers() ==
             MqSubscriberReliable.Supervisor.stream_readers(Source.Supervisor.opts())

    assert Source.Supervisor.kafka_readers() == MqSubscriberReliable.Supervisor.kafka_readers(Source.Supervisor.opts())

    assert Source.Supervisor.dlq_readers() == MqSubscriberReliable.Supervisor.dlq_readers(Source.Supervisor.opts())

    assert [%{component: "mq_reader:ingest-dlq:ingest.orders", name: reader}] = Dlq.Supervisor.dlq_readers()
    assert reader == Dlq.Supervisor.reader_name()

    assert [dlq_topic] = Dlq.Supervisor.opts()[:topics]
    assert {Core.Mq.Dlq.Reader, dlq_reader} = dlq_topic[:reader]
    assert dlq_reader[:subscriber_name] == ProjectIngest.Source.Subscriber.subscriber_name()
    assert dlq_topic[:subscriber][:name] == Dlq.Supervisor.subscriber_name()
    assert dlq_topic[:subscriber][:name] != subscriber[:name]
    assert dlq_topic[:subscriber][:from_message] == subscriber[:from_message]
    assert dlq_topic[:subscriber][:on_message] == subscriber[:on_message]

    ingest_env = Application.get_env(:project, Source.Supervisor)
    dlq_env = Application.get_env(:project, Dlq.Supervisor)

    restore_config!(Source.Supervisor)
    restore_config!(Dlq.Supervisor)
    Application.put_env(:project, Source.Supervisor, Keyword.put(ingest_env, :enabled, false))
    Application.put_env(:project, Dlq.Supervisor, Keyword.put(dlq_env, :enabled, false))

    assert Source.Supervisor.opts()[:enabled] == false
    assert Source.Supervisor.start_link([]) == :ignore
    assert Source.Supervisor.watch_list() == []
    assert Source.Supervisor.stream_readers() == []
    assert Source.Supervisor.kafka_readers() == []
    assert Source.Supervisor.dlq_readers() == []

    assert Dlq.Supervisor.opts()[:enabled] == false
    assert Dlq.Supervisor.start_link([]) == :ignore
    assert Dlq.Supervisor.watch_list() == []
    assert Dlq.Supervisor.dlq_readers() == []

    for {reader, read} <- [
          {Core.Mq.Stream.Reader, &Source.Supervisor.stream_readers/0},
          {Core.Mq.Kafka.Reader, &Source.Supervisor.kafka_readers/0}
        ] do
      Application.put_env(:project, Source.Supervisor, Keyword.merge(ingest_env, enabled: true, reader: {reader, []}))

      assert [%{component: "mq_reader:ingest:ingest.orders", name: name}] = read.()
      assert name == Source.Supervisor.reader_name()
    end
  end

  test "реакция: subscribers/0 — источник и дерева, и Core.Outbox.Test.drain/2" do
    subscribers = Reaction.Supervisor.subscribers()

    assert subscribers == [Reaction.Subscriber.opts()]

    assert Enum.map(Reaction.Supervisor.opts()[:topics], &Keyword.delete(&1[:subscriber], :context_factory)) ==
             subscribers
  end

  test "провайдеры PromEx — те же списки, что у деревьев" do
    plugins = Map.new(ProjectApp.PromEx.plugins())

    assert plugins[Core.Outbox.PromEx][:poll_rate] == 5_000
    assert plugins[Core.Es.PromEx][:poll_rate] == 5_000
    assert plugins[Core.Workers.PromEx][:poll_rate] == 5_000

    mq = plugins[Core.Mq.PromEx]

    assert mq[:poll_rate] == 5_000
    assert mq[:dlq_repo] == Project.Infra.DAO
    assert mq[:stream_readers] == {ProjectApp.PromEx.Mq, :stream_readers, []}
    assert mq[:kafka_readers] == {ProjectApp.PromEx.Mq, :kafka_readers, []}
    assert mq[:dlq_readers] == {ProjectApp.PromEx.Mq, :dlq_readers, []}

    es = plugins[Core.Es.PromEx]

    assert es[:projections] == {ProjectApp.Application, :projection_opts, []}
    assert es[:processes] == {ProjectApp.Application, :processes, []}

    assert plugins[Core.Cache.PromEx][:sizes] == {ProjectApp.PromEx.Caches, :sizes, []}

    assert plugins[Core.Workers.PromEx][:watch] == {ProjectApp.Application, :watch_list, []}

    assert ProjectApp.PromEx.Mq.stream_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.stream_readers()) ++ Source.Supervisor.stream_readers()

    assert ProjectApp.PromEx.Mq.kafka_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.kafka_readers()) ++ Source.Supervisor.kafka_readers()

    assert ProjectApp.PromEx.Mq.dlq_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.dlq_readers()) ++
               Source.Supervisor.dlq_readers() ++ Dlq.Supervisor.dlq_readers()
  end

  test "caches/0 и провайдер размеров — Cachex кеша индекса" do
    caches = Enum.flat_map(ProjectApp.contexts(), & &1.caches())

    assert caches == [Index.ReadRepo.Cached.cache()]
    assert Project.Domain.Orders.Supervision.caches() == caches

    for cache <- caches, do: assert(Process.whereis(cache) != nil, "Cachex #{inspect(cache)} не запущен")

    sizes = ProjectApp.PromEx.Caches.sizes()

    assert Enum.map(sizes, & &1.cache) == Enum.map(caches, &inspect/1)
    assert Enum.all?(sizes, fn %{size: size} -> is_integer(size) and size >= 0 end)
  end

  test "провайдеры Mq: включённое дерево контекста попадает в список" do
    restore_config!(Reaction.Supervisor)

    Application.put_env(
      :project,
      Reaction.Supervisor,
      Keyword.put(Application.get_env(:project, Reaction.Supervisor), :enabled, true)
    )

    assert Project.Domain.Orders.Supervision.stream_readers() == Reaction.Supervisor.stream_readers()

    assert ProjectApp.PromEx.Mq.stream_readers() ==
             Reaction.Supervisor.stream_readers() ++ Source.Supervisor.stream_readers()

    assert ProjectApp.PromEx.Mq.stream_readers() != []
  end

  # ---

  defp started_children do
    ProjectApp.Supervisor
    |> Supervisor.which_children()
    |> Enum.reverse()
  end

  # `:ignore` ребёнка (`enabled: false`) виден в `which_children/1` с `pid: :undefined`: порядок
  # объявления сохраняется, а процесса нет.
  defp running?(children, child) do
    case List.keyfind(children, child, 0) do
      {^child, pid, :supervisor, _modules} when is_pid(pid) -> true
      _not_started -> false
    end
  end

  # Тумблер каждого ключевого ребёнка — тот же, что читает `start/2`: список наблюдения и дерево
  # MUST расходиться только вместе.
  defp expected_children do
    [
      {ProjectApp.PromEx, running_state(ProjectApp.PromEx.enabled?())},
      {Project.Infra.DAO, :running},
      {Outbox.Supervisor, running_state(ProjectApp.Application.outbox_opts()[:enabled])},
      {Projection.Supervisor, running_state(ProjectApp.Application.projection_opts()[:enabled])},
      {Order.Process, running_state(ProjectApp.Application.process_opts(Order.Process)[:enabled])},
      {Index.Cache, running_state(Project.Domain.Orders.Supervision.cache_opts()[:enabled])},
      {Reaction.Supervisor, running_state(Reaction.Supervisor.opts()[:enabled])},
      {Source.Supervisor, running_state(Source.Supervisor.opts()[:enabled])},
      {Dlq.Supervisor, running_state(Dlq.Supervisor.opts()[:enabled])}
    ]
  end

  defp running_state(true), do: :running
  defp running_state(false), do: :ignored

  defp assert_names_registered!(watch) do
    for %{name: name} <- watch do
      assert GenServer.whereis(name) != nil, "процесс #{inspect(name)} из watch_list не зарегистрирован"
    end
  end

  defp assert_unique_components!(watch) do
    components = Enum.map(watch, & &1.component)

    assert components == Enum.uniq(components),
           "метки watch_list повторяются: #{inspect(components -- Enum.uniq(components))}"
  end

  defp assert_unique_names!(watch) do
    names = Enum.map(watch, & &1.name)

    assert names == Enum.uniq(names),
           "имена watch_list повторяются: #{inspect(names -- Enum.uniq(names))}"
  end

  defp restore_config!(key) do
    previous = Application.fetch_env(:project, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:project, key, value)
        :error -> Application.delete_env(:project, key)
      end
    end)
  end
end
