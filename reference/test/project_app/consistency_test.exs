defmodule ProjectApp.ConsistencyTest do
  @moduledoc """
  Согласованность собранного приложения: дерево процессов, списки наблюдения, провайдеры
  метрик и списки тестовых подписчиков — под текущей конфигурацией overlay.

  Деревья ради чистых списков не поднимаются: `watch_list/1` и `children/0` — функции опций,
  их результат сверяется с тем же тумблером, что и старт.
  """

  use ProjectTest.DataCase, async: false

  alias Core.Es.Projection.Supervisor, as: ProjectionSupervisor
  alias Core.Outbox.Supervisor, as: OutboxSupervisor
  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Reaction
  alias ProjectApp.Application, as: App
  alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
  alias ProjectIngest.Source.Supervisor, as: Ingest

  @key_children [
    ProjectApp.PromEx,
    Project.Infra.DAO,
    OutboxSupervisor,
    ProjectionSupervisor,
    Order.Process,
    Reaction.Supervisor,
    Ingest,
    DlqSupervisor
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

  test "дерево: относительный порядок ключевых детей и отсутствие выключенных процессов" do
    children = started_children()
    ids = Enum.map(children, &elem(&1, 0))

    indexes =
      @key_children
      |> Enum.filter(&(&1 in ids))
      |> Enum.map(&Enum.find_index(ids, fn child -> child == &1 end))

    assert indexes == Enum.sort(indexes), "порядок ключевых детей нарушен: #{inspect(ids)}"

    for {child, state} <- expected_children() do
      case state do
        :absent ->
          refute child in ids, "выключенный компонент объявлен ребёнком: #{inspect(child)}"

        :running ->
          assert running?(children, child), "процесс #{inspect(child)} не запущен по тумблеру"

        :ignored ->
          refute running?(children, child), "выключенный компонент оставил процесс: #{inspect(child)}"
      end
    end
  end

  test "watch_list overlay: только запущенные процессы и уникальные метки" do
    watch = App.watch_list()

    assert Enum.any?(watch, &(&1.name == ProjectApp.PromEx)) == ProjectApp.PromEx.enabled?(),
           "PromEx в watch_list расходится с тумблером старта"

    expected =
      if ProjectApp.PromEx.enabled?(),
        do: [%{component: "prom_ex", name: ProjectApp.PromEx}] ++ Ingest.watch_list(),
        else: Ingest.watch_list()

    assert watch == expected, "watch_list overlay разошёлся с включёнными компонентами"
    assert_names_registered!(watch)
    assert_unique_components!(watch)
    assert_unique_names!(watch)
  end

  test "выключенные деревья не дают элементов, включённые дают полный список" do
    assert OutboxSupervisor.watch_list(App.outbox_opts()) == []
    assert ProjectionSupervisor.watch_list(App.projection_opts()) == []
    assert Order.Process.watch_list(App.process_opts(Order.Process)) == []
    assert Reaction.Supervisor.watch_list() == []
    assert Reaction.Supervisor.children() == []

    restore_config!(OutboxSupervisor)
    Application.put_env(:project_app, OutboxSupervisor, @outbox_enabled)

    outbox = OutboxSupervisor.watch_list(App.outbox_opts())

    assert Enum.map(outbox, & &1.component) == [
             "outbox_connection",
             "outbox_writer:stream",
             "outbox_poller:stream",
             "outbox_cleaner"
           ]

    assert_unique_components!(outbox)

    restore_config!(ProjectionSupervisor)
    Application.put_env(:project_app, ProjectionSupervisor, enabled: true, await: :poll)

    assert ProjectionSupervisor.watch_list(App.projection_opts()) == [
             %{component: "es_projection:order_list", name: Order.Projection}
           ]

    restore_config!(Order.Process)
    Application.put_env(:project_app, Order.Process, enabled: true)

    assert Order.Process.watch_list(App.process_opts(Order.Process)) == [
             %{component: "es_aggregate_process:order", name: Order.Process}
           ]

    restore_config!(Reaction.Supervisor)
    Application.put_env(:project_app, Reaction.Supervisor, enabled: true)

    assert Reaction.Supervisor.children() != []
    assert [%{component: "mq_reader:order-reaction:orders"}] = Reaction.Supervisor.stream_readers()
    assert Reaction.Supervisor.kafka_readers() == []
    assert Reaction.Supervisor.dlq_readers() == []

    watch = Reaction.Supervisor.watch_list()

    assert Enum.any?(watch, &(&1.component == "mq_subscriber:order-reaction:orders"))
    assert_unique_components!(watch)
  end

  test "дерево источника: подписчики, читатели и перечитывание DLQ — списки дерева" do
    assert Ingest.subscribers() == [ProjectIngest.Source.Subscriber.opts()]

    assert [subscriber] = Ingest.subscribers()
    assert [topic] = Ingest.opts()[:topics]
    tree_subscriber = topic[:subscriber]

    assert Keyword.delete(tree_subscriber, :context_factory) == subscriber

    assert {Core.Mq.Dlq.Writer, writer} = Ingest.opts()[:dlq_writer]
    assert writer[:repo] == Project.Infra.DAO
    assert writer[:subscriber_name] == ProjectIngest.Source.Subscriber.subscriber_name()
    assert writer[:name] == Ingest.dlq_writer_name()

    assert Ingest.stream_readers() == SubscriberSupervisor.stream_readers(Ingest.opts())
    assert Ingest.kafka_readers() == SubscriberSupervisor.kafka_readers(Ingest.opts())

    assert Ingest.dlq_readers() ==
             SubscriberSupervisor.dlq_readers(Ingest.opts()) ++ DlqSupervisor.dlq_readers()

    assert [%{component: "mq_reader:ingest-dlq:ingest.orders", name: reader}] = DlqSupervisor.dlq_readers()
    assert reader == DlqSupervisor.reader_name()

    assert [dlq_topic] = DlqSupervisor.opts()[:topics]
    assert {Core.Mq.Dlq.Reader, dlq_reader} = dlq_topic[:reader]
    assert dlq_reader[:subscriber_name] == ProjectIngest.Source.Subscriber.subscriber_name()
    assert dlq_topic[:subscriber][:name] == DlqSupervisor.subscriber_name()
    assert dlq_topic[:subscriber][:name] != subscriber[:name]
    assert dlq_topic[:subscriber][:from_message] == subscriber[:from_message]
    assert dlq_topic[:subscriber][:on_message] == subscriber[:on_message]

    ingest_env = Application.get_env(:project_app, Ingest)
    dlq_env = Application.get_env(:project_app, DlqSupervisor)

    restore_config!(Ingest)
    restore_config!(DlqSupervisor)
    Application.put_env(:project_app, Ingest, Keyword.put(ingest_env, :enabled, false))
    Application.put_env(:project_app, DlqSupervisor, Keyword.put(dlq_env, :enabled, false))

    assert Ingest.children() == []
    assert Ingest.watch_list() == []
    assert Ingest.stream_readers() == []
    assert Ingest.kafka_readers() == []
    assert Ingest.dlq_readers() == []

    for {reader, read} <- [
          {Core.Mq.Stream.Reader, &Ingest.stream_readers/0},
          {Core.Mq.Kafka.Reader, &Ingest.kafka_readers/0}
        ] do
      Application.put_env(:project_app, Ingest, Keyword.merge(ingest_env, enabled: true, reader: {reader, []}))

      assert [%{component: "mq_reader:ingest:ingest.orders", name: name}] = read.()
      assert name == Ingest.reader_name()
    end
  end

  test "реакция: subscribers/0 — источник и дерева, и Core.Outbox.Test.drain/2" do
    subscribers = Reaction.Supervisor.subscribers()

    assert subscribers == [Reaction.Subscriber.opts()]
    assert Enum.map(Reaction.Supervisor.opts()[:topics], & &1[:subscriber]) == subscribers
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

    assert es[:projections] == {App, :projection_opts, []}
    assert es[:processes] == {App, :processes, []}

    assert plugins[Core.Workers.PromEx][:watch] == {App, :watch_list, []}

    assert ProjectApp.PromEx.Mq.stream_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.stream_readers()) ++ Ingest.stream_readers()

    assert ProjectApp.PromEx.Mq.kafka_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.kafka_readers()) ++ Ingest.kafka_readers()

    assert ProjectApp.PromEx.Mq.dlq_readers() ==
             Enum.flat_map(ProjectApp.contexts(), & &1.dlq_readers()) ++ Ingest.dlq_readers()
  end

  test "провайдеры Mq: включённое дерево контекста попадает в список" do
    restore_config!(Reaction.Supervisor)
    Application.put_env(:project_app, Reaction.Supervisor, enabled: true)

    assert Project.Domain.Orders.Supervision.stream_readers() == Reaction.Supervisor.stream_readers()
    assert ProjectApp.PromEx.Mq.stream_readers() == Reaction.Supervisor.stream_readers() ++ Ingest.stream_readers()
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
      {OutboxSupervisor, running_state(App.outbox_opts()[:enabled])},
      {ProjectionSupervisor, running_state(App.projection_opts()[:enabled])},
      {Order.Process, running_state(App.process_opts(Order.Process)[:enabled])},
      {Reaction.Supervisor, child_state(Reaction.Supervisor.children())},
      {Ingest, child_state(Ingest.children())},
      {DlqSupervisor, child_state(DlqSupervisor.children())}
    ]
  end

  defp running_state(true), do: :running
  defp running_state(false), do: :ignored

  defp child_state([]), do: :absent
  defp child_state([_child | _rest]), do: :running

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
    previous = Application.fetch_env(:project_app, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:project_app, key, value)
        :error -> Application.delete_env(:project_app, key)
      end
    end)
  end
end
