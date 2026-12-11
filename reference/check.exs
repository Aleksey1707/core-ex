# Runtime-приёмка reference-приложения профилей `app-crud`, `app-es` и `app-integration`.
#
# Запуск из каталога reference (так зовёт `make reference-check`):
#
#     MIX_ENV=check mix run --no-start --no-compile check.exs
#
# Живой брокер не нужен: optional-клиенты не собираются, доставка не поднимается, вход внешней
# системы читает fake-источник.
# База — только `project_reference_check`; `core_test*` не трогается.
#
# Tagged-прогоны (`make reference-stream`/`reference-kafka`) принимают `--tag rabbit_stream` или
# `--tag kafka` (синоним `--only`): тот же старт приложения, но внешняя запись публикуется через
# публичный адаптер брокера, а заказ создаёт живой читатель источника.

defmodule ReferenceCheck do
  @moduledoc false

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias Project.Domain.Orders.Index
  alias Project.Infra.DAO

  @tables ~w(
    outbox es_events es_snapshots es_checkpoints es_key_reservations es_subject_keys
    mq_dlq mq_kafka_offsets mq_kafka_leases inventory_items order_shipments order_list order_index
  )

  @additive_fragment "add_inventory_note"

  @profiles ~w(app-crud app-es app-integration)
  @tags ~w(rabbit_stream kafka dlq cluster)
  @tagged_timeout_ms 30_000
  @dlq_pending_event [:prom_ex, :plugin, :mq, :dlq_reader, :pending]
  @cache_size_event [:prom_ex, :plugin, :cache, :size]

  @cluster_query "reference.internal"
  @failover_topic "reference.failover"
  @failover_published_tag :outbox_published
  @failover_count 6
  @failover_batch_size 2
  @failover_lock_duration_seconds 1
  @failover_idle_min_ms 10
  @failover_poll_interval_ms 50
  @failover_rto_limit_ms 5_000
  @failover_timeout_ms 10_000
  @failover_poller ProjectTest.OutboxPoller
  @failover_writer ProjectTest.OutboxWriter

  @key_children [
    ProjectApp.PromEx,
    Project.Infra.DAO,
    Core.Outbox.Supervisor,
    Core.Es.Projection.Supervisor,
    Project.Domain.Orders.Order.Process,
    Project.Domain.Orders.Index.Cache,
    Project.Domain.Orders.Order.Reaction.Supervisor,
    ProjectIngest.Source.Supervisor,
    ProjectIngest.Dlq.Supervisor
  ]

  @spec main() :: :ok

  def main do
    # Миграции в одной VM загружаются повторно (чистая установка, baseline, откат):
    # переопределение их модулей — ожидаемо, шум в выводе не нужен.
    Code.compiler_options(ignore_module_conflict: true)

    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)

    case tag(System.argv()) do
      nil -> deterministic()
      tag -> tagged(tag)
    end
  end

  defp deterministic do
    phase("optional-клиенты отсутствуют", &check_optional_clients!/0)
    phase("чистая установка и таблицы библиотеки", &check_clean_install!/0)
    phase("ожидающая аддитивная миграция", &check_pending_migration!/0)
    phase("release-задачи migrate / rollback / requeue / republish", &check_release_tasks!/0)
    phase("старт OTP-приложения", &start_application!/0)

    passed =
      for profile <- @profiles do
        phase(profile, profile_fun(profile))
        profile
      end

    assert_equal!(passed, @profiles, "пройдены все профили")
    IO.puts("reference-check: профили #{Enum.join(@profiles, ", ")} — ok")

    phase("release-задачи на непустых таблицах", &check_release_on_data!/0)
    phase("postgres dlq: отклонение, возврат и перечитывание", &check_postgres_dlq!/0)
    phase("failover outbox: перенос активного поллера", &check_outbox_failover!/0)
    phase("согласованность дерева, наблюдения и провайдеров", &check_consistency!/0)
    phase("остановка OTP-приложения", &stop_application!/0)

    IO.puts("reference-check: ok")
  end

  defp tagged("cluster") do
    phase("чистая установка и таблицы библиотеки", &check_clean_install!/0)
    phase("старт OTP-приложения", &start_application!/0)
    phase("cluster-контракт очереди outbox", &check_outbox_cluster!/0)
    phase("остановка OTP-приложения", &stop_application!/0)

    IO.puts("reference-check: cluster — ok")
  end

  defp tagged(tag) do
    phase("optional-клиенты тега #{tag}", fn -> check_tagged_clients!(tag) end)
    phase("чистая установка и таблицы библиотеки", &check_clean_install!/0)
    if tag == "kafka", do: create_kafka_topic!()
    phase("старт OTP-приложения", fn -> start_application!(false) end)
    phase("согласованность дерева, наблюдения и провайдеров", &check_consistency!/0)

    if tag == "dlq" do
      phase("внешняя запись через stream и Postgres DLQ", &check_tagged_dlq!/0)
    else
      phase("внешняя запись через #{tag}", fn -> check_tagged_source!(tag) end)
    end

    phase("остановка OTP-приложения", &stop_application!/0)

    IO.puts("reference-check: #{tag} — ok")
  end

  defp tag(argv) do
    case tag_value(argv) do
      nil -> nil
      tag when tag in @tags -> tag
      other -> raise("неизвестный тег #{inspect(other)}: ожидается #{Enum.join(@tags, " или ")}")
    end
  end

  defp tag_value(argv) do
    Enum.find_value(["--tag", "--only"], fn flag ->
      index = Enum.find_index(argv, &(&1 == flag))
      index && Enum.at(argv, index + 1)
    end)
  end

  # ===== фазы =====

  defp check_optional_clients! do
    for module <- [Core.Mq.Stream.Connection, Core.Mq.Stream.Reader, Core.Mq.Kafka.Writer, Core.Mq.Kafka.Reader] do
      if Code.ensure_loaded?(module),
        do: raise("optional-клиент собран: #{inspect(module)}")
    end
  end

  defp check_tagged_clients!("rabbit_stream") do
    require_loaded!([Core.Mq.Stream.Connection, Core.Mq.Stream.Reader, Core.Mq.Stream.Writer])
    require_absent!([Core.Mq.Kafka.Writer, Core.Mq.Kafka.Reader])
  end

  defp check_tagged_clients!("kafka") do
    require_loaded!([Core.Mq.Kafka.Writer, Core.Mq.Kafka.Reader])
    require_absent!([Core.Mq.Stream.Connection, Core.Mq.Stream.Reader])
  end

  # Postgres DLQ проверяется поверх живого RabbitMQ Stream: источник и его отказ — настоящие.
  defp check_tagged_clients!("dlq"), do: check_tagged_clients!("rabbit_stream")

  defp require_loaded!(modules) do
    for module <- modules do
      if not Code.ensure_loaded?(module), do: raise("tagged: адаптер не собран: #{inspect(module)}")
    end
  end

  defp require_absent!(modules) do
    for module <- modules do
      if Code.ensure_loaded?(module), do: raise("tagged: собран адаптер другого брокера: #{inspect(module)}")
    end
  end

  # Топик Kafka создаётся до старта приложения: автосоздание в compose выключено, и читатель
  # неизвестного топика до его появления только повторял бы подписку.
  defp create_kafka_topic! do
    {:ok, _apps} = Application.ensure_all_started(:brod)

    config = %{
      name: ProjectIngest.Source.Subscriber.topic(),
      num_partitions: 1,
      replication_factor: 1,
      assignments: [],
      configs: []
    }

    case apply(:brod, :create_topics, [ProjectApp.Application.kafka_endpoints(), [config], %{timeout: 10_000}]) do
      :ok ->
        :ok

      {:error, reason} ->
        if existing_topic?(reason),
          do: :ok,
          else: raise("tagged kafka: топик не создан: #{inspect(reason)}")
    end
  end

  # Повторный прогон идёт на живом брокере с тем же топиком; :brod отдаёт «уже существует»
  # кодом ошибки или текстом брокера в зависимости от версии.
  defp existing_topic?(:topic_already_exists), do: true
  defp existing_topic?(36), do: true
  defp existing_topic?(reason) when is_binary(reason), do: String.contains?(reason, "already exists")
  defp existing_topic?(_reason), do: false

  defp check_clean_install! do
    reset_database!()
    :ok = ProjectApp.Release.migrate()

    with_repo(fn repo ->
      missing = @tables -- MapSet.to_list(table_names(repo))

      if missing != [], do: raise("нет таблиц: #{Enum.join(missing, ", ")}")

      expected = length(migration_versions())
      actual = scalar!(repo, "SELECT count(*) FROM schema_migrations")

      if actual != expected,
        do: raise("применено миграций #{actual}, ожидалось #{expected}")
    end)
  end

  defp check_pending_migration! do
    {baseline, additive} = additive_versions()

    reset_database!()

    with_repo(fn repo ->
      Ecto.Migrator.run(repo, :up, to: baseline)

      assert_equal!(applied_version(repo), baseline, "БД осталась на базовой версии")
    end)

    assert_equal!(column?(:note), false, "аддитивной колонки ещё нет")

    :ok = ProjectApp.Release.migrate()

    assert_equal!(column?(:note), true, "Release.migrate догнал аддитивную миграцию")
    assert_equal!(applied_version!(), List.last(migration_versions()), "в БД все миграции")

    :ok = ProjectApp.Release.rollback(additive)

    assert_equal!(column?(:note), false, "Release.rollback откатил аддитивную миграцию")
    assert_equal!(applied_version!(), baseline, "после rollback осталась базовая версия")

    :ok = ProjectApp.Release.migrate()

    assert_equal!(column?(:note), true, "повторный Release.migrate вернул аддитивную миграцию")
    assert_equal!(applied_version!(), List.last(migration_versions()), "в БД снова все миграции")
  end

  defp check_release_tasks! do
    :ok = ProjectApp.Release.outbox_requeue(:all)
    :ok = ProjectApp.Release.outbox_republish_since(DateTime.utc_now())
    :ok = ProjectApp.Release.dlq_requeue(:all)
  end

  # Повторный прогон release-задач на непустых таблицах: `:failed`-запись возвращается
  # `outbox_requeue/1`, а окно событий `order.placed` переопубликовывается в outbox.
  defp check_release_on_data! do
    alias Core.Outbox

    topic = Outbox.Topic.new!("reference.release")
    _ = DAO.query!("DELETE FROM outbox WHERE topic = $1", ["reference.release"])

    failed = fail_outbox_record!(topic)

    assert_equal!(outbox_row(topic), {"failed", 1}, "синтетическая запись outbox попала в :failed")
    :ok = ProjectApp.Release.outbox_requeue(:all)
    assert_equal!(outbox_row(topic), {"new", 0}, "outbox_requeue вернул :failed-запись в :new")

    orders_before = outbox_topic_count("orders")

    :ok = ProjectApp.Release.outbox_republish_since(~U[2000-01-01 00:00:00Z])

    orders_after = outbox_topic_count("orders")

    if orders_after <= orders_before do
      raise("outbox_republish_since не добавил записей топика orders: было #{orders_before}, стало #{orders_after}")
    end

    IO.puts(
      "reference-check: release: failed_id=#{Core.Prim.unwrap(failed.id)} " <>
        "orders_republished=#{orders_after - orders_before}"
    )
  end

  defp fail_outbox_record!(topic) do
    alias Core.Outbox

    repo = Core.Config.outbox_repo()
    context = Project.ContextFactory.system()

    {:ok, record} =
      Outbox.Record.new(topic, Outbox.Key.new!("reference-release"), Outbox.Name.new!("reference-release"), %{
        "release" => true
      })

    now = DateTime.utc_now()
    {:ok, locked_until} = Outbox.LockedUntil.new(DateTime.add(now, 60, :second))
    {:ok, updated_at} = Outbox.UpdatedAt.new(now)
    {:ok, reserved} = Outbox.Record.reserve(record, locked_until, Outbox.LeaseID.new(), updated_at)
    :ok = repo.append([reserved], context)
    {:ok, max_attempts} = Outbox.Attempts.new(1)
    {:ok, message} = Outbox.ErrorMessage.create("reference release requeue")
    {:ok, failed} = Outbox.Record.record_failure(reserved, message, max_attempts, updated_at)
    :ok = repo.save_results([failed], context)
    failed
  end

  defp assert_overlay! do
    projection = Application.fetch_env!(:project, Core.Es.Projection.Supervisor)
    outbox = Application.fetch_env!(:project, Core.Outbox.Supervisor)
    process = ProjectApp.Application.process_opts(Project.Domain.Orders.Order.Process)

    assert_equal!(projection[:await], :inline, "overlay: ожидание проекции inline, а не poll")
    assert_equal!(outbox[:enabled], false, "overlay: очередь outbox выключена")
    assert_equal!(process[:enabled], false, "overlay: процесс заказа выключен")

    cache = Application.fetch_env!(:project, Core.Cache.ReadRepo.Supervisor)

    assert_equal!(cache[:enabled], true, "overlay: дерево кеша включено")
    assert_equal!(cache[:invalidator][:enabled], false, "overlay: инвалидатор выключен подчинённым тумблером")
  end

  # Cluster-контракт очереди без лидер-элекции: включённая очередь вместе с кластеризацией не
  # стартует, `allow_cluster: true` стартует с warning, второе дерево на ноде не поднимается,
  # после остановки процессов нет. Проверка не требует живого брокера.
  defp check_outbox_cluster! do
    alias Core.Outbox.Supervisor, as: OutboxSupervisor

    rejected =
      try do
        OutboxSupervisor.start_link(Keyword.put(cluster_outbox_opts(), :cluster_query, @cluster_query))
        nil
      rescue
        error in ArgumentError -> error
      end

    cond do
      rejected == nil ->
        raise("cluster: включённая очередь стартовала без allow_cluster")

      not String.contains?(Exception.message(rejected), "allow_cluster") ->
        raise("cluster: отказ без allow_cluster другой формы: #{Exception.message(rejected)}")

      true ->
        :ok
    end

    assert_equal!(Process.whereis(OutboxSupervisor), nil, "cluster: дерево без allow_cluster не поднято")

    ExUnit.start(autorun: false)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, _pid} =
          cluster_outbox_opts()
          |> Keyword.put(:cluster_query, @cluster_query)
          |> Keyword.put(:allow_cluster, true)
          |> OutboxSupervisor.start_link()
      end)

    if not String.contains?(log, "allow_cluster"),
      do: raise("cluster: allow_cluster: true стартовал без warning")

    pid = Process.whereis(OutboxSupervisor)
    if pid == nil, do: raise("cluster: включённое дерево с allow_cluster не зарегистрировалось")

    started =
      cluster_outbox_opts()
      |> Keyword.put(:cluster_query, @cluster_query)
      |> Keyword.put(:allow_cluster, true)
      |> OutboxSupervisor.start_link()

    assert_equal!(started, {:error, {:already_started, pid}}, "cluster: второе дерево на ноде не стартует")

    :ok = Supervisor.stop(pid)

    for name <- [OutboxSupervisor, ReferenceCheck.ClusterPoller, ReferenceCheck.ClusterWriter, Core.Outbox.Cleaner] do
      if Process.whereis(name) != nil, do: raise("cluster: процесс #{inspect(name)} жив после остановки")
    end

    IO.puts(
      "reference-check: cluster: allow_cluster=warning poller=#{inspect(ReferenceCheck.ClusterPoller)} " <>
        "restart={:already_started, _} stopped=:ok"
    )
  end

  defp cluster_outbox_opts do
    [
      enabled: true,
      pollers: [
        [
          name: ReferenceCheck.ClusterPoller,
          label: "cluster",
          topics: {:only, ["reference.cluster"]},
          writer: {ProjectTest.OutboxWriter, name: ReferenceCheck.ClusterWriter, owner: self(), delay_ms: 0}
        ]
      ],
      batch_size: 10,
      idle_min_ms: 10,
      poll_interval_ms: 50,
      lock_duration_seconds: 5,
      max_attempts: 1,
      published_ttl_seconds: 3_600,
      cleaner_interval_ms: 3_600_000,
      context_factory: &Project.ContextFactory.system/0
    ]
  end

  defp start_application!(optional_clients? \\ true) do
    {:ok, _apps} = Application.ensure_all_started(:project)

    if Process.whereis(ProjectApp.Supervisor) == nil, do: raise("ProjectApp.Supervisor не запущен")

    assert_equal!(
      Application.get_env(:project, Project.Authz)[:impl],
      Project.Authz.Stub,
      "выбрана заглушка Authz"
    )

    assert_equal!(Project.Authz.namespaces(), ProjectApp.authz_namespaces(), "реестр пространств порта")
    :ok = Project.Authz.validate!()

    if optional_clients?, do: check_optional_clients!()
  end

  # Порядок детей, тумблеры, список наблюдения, провайдеры PromEx и списки подписчиков — одна
  # проверка: расхождение любого из них означает, что метрика или алерт смотрят не туда.
  defp check_consistency! do
    assert_overlay!()

    children = started_children()
    ids = Enum.map(children, &elem(&1, 0))

    indexes =
      @key_children
      |> Enum.filter(&(&1 in ids))
      |> Enum.map(&Enum.find_index(ids, fn child -> child == &1 end))

    assert_equal!(indexes, Enum.sort(indexes), "порядок ключевых детей: #{inspect(ids)}")

    expected = [
      {ProjectApp.PromEx, ProjectApp.PromEx.enabled?()},
      {Project.Infra.DAO, true},
      {Core.Outbox.Supervisor, ProjectApp.Application.outbox_opts()[:enabled]},
      {Core.Es.Projection.Supervisor, ProjectApp.Application.projection_opts()[:enabled]},
      {Project.Domain.Orders.Order.Process,
       ProjectApp.Application.process_opts(Project.Domain.Orders.Order.Process)[:enabled]},
      {Project.Domain.Orders.Index.Cache, true},
      {Project.Domain.Orders.Order.Reaction.Supervisor,
       Project.Domain.Orders.Order.Reaction.Supervisor.opts()[:enabled]},
      {ProjectIngest.Source.Supervisor, ProjectIngest.Source.Supervisor.opts()[:enabled]},
      {ProjectIngest.Dlq.Supervisor, ProjectIngest.Dlq.Supervisor.opts()[:enabled]}
    ]

    for {child, running?} <- expected do
      if running?(children, child) != running?,
        do: raise("процесс #{inspect(child)} расходится с тумблером старта")
    end

    watch = ProjectApp.Application.watch_list()

    if Enum.any?(watch, &(&1.name == ProjectApp.PromEx)) != ProjectApp.PromEx.enabled?(),
      do: raise("PromEx в watch_list расходится с тумблером старта")

    for %{name: name} <- watch do
      if GenServer.whereis(name) == nil, do: raise("процесс #{inspect(name)} из watch_list не зарегистрирован")
    end

    components = Enum.map(watch, & &1.component)

    if components != Enum.uniq(components),
      do: raise("метки watch_list повторяются: #{inspect(components -- Enum.uniq(components))}")

    sources =
      Core.Outbox.Supervisor.watch_list(ProjectApp.Application.outbox_opts()) ++
        Core.Es.Projection.Supervisor.watch_list(ProjectApp.Application.projection_opts()) ++
        Enum.flat_map(ProjectApp.contexts(), & &1.watch_list()) ++
        ProjectIngest.Source.Supervisor.watch_list() ++
        ProjectIngest.Dlq.Supervisor.watch_list()

    for item <- sources do
      if item not in watch, do: raise("элемент #{inspect(item)} не попал в ProjectApp.Application.watch_list/0")
    end

    assert_equal!(Core.Outbox.Supervisor.watch_list(ProjectApp.Application.outbox_opts()), [], "outbox выключен")

    assert_equal!(
      Core.Es.Projection.Supervisor.watch_list(ProjectApp.Application.projection_opts()),
      [],
      "проекции выключены"
    )

    assert_equal!(
      Project.Domain.Orders.Order.Process.watch_list(
        ProjectApp.Application.process_opts(Project.Domain.Orders.Order.Process)
      ),
      [],
      "процесс агрегата выключен"
    )

    caches = Enum.flat_map(ProjectApp.contexts(), & &1.caches())

    assert_equal!(caches, [Index.ReadRepo.Cached.cache()], "caches/0 контекста — Cachex кеша индекса")
    assert_equal!(Project.Domain.Orders.Supervision.caches(), caches, "caches/0 контекста заказов")

    for cache <- caches do
      if Process.whereis(cache) == nil, do: raise("Cachex #{inspect(cache)} из caches/0 не запущен")
    end

    assert_equal!(Project.Domain.Orders.Order.Reaction.Supervisor.watch_list(), [], "реакция выключена")

    assert_equal!(
      Project.Domain.Orders.Order.Reaction.Supervisor.start_link([]),
      :ignore,
      "корень реакции отдаёт :ignore"
    )

    if ProjectIngest.Source.Supervisor.opts()[:enabled] != true, do: raise("источник внешней системы выключен")
    if ProjectIngest.Source.Supervisor.watch_list() == [], do: raise("источник не наблюдается")

    if ProjectIngest.Dlq.Supervisor.opts()[:enabled] != true, do: raise("перечитывание DLQ выключено")
    if ProjectIngest.Dlq.Supervisor.watch_list() == [], do: raise("перечитывание DLQ не наблюдается")

    check_dlq_tree!()
    check_prom_ex!()
    check_subscribers!()
    check_tagged_readers!()
  end

  # Дерево перечитывания DLQ: тот же обработчик входа, отдельный подписчик, свой DLQ-writer и
  # читатель на топике источника. Расхождение любого из них означает, что возврат записи
  # читает не тот код или пишет не в тот namespace.
  defp check_dlq_tree! do
    alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
    alias ProjectIngest.Source.Subscriber

    unless running?(started_children(), DlqSupervisor),
      do: raise("корень перечитывания DLQ не поднят деревом приложения")

    if DlqSupervisor.watch_list() == [], do: raise("дерево перечитывания DLQ не наблюдается")

    [source_topic] = ProjectIngest.Source.Supervisor.opts()[:topics]
    [dlq_topic] = DlqSupervisor.opts()[:topics]
    source = source_topic[:subscriber]
    dlq = dlq_topic[:subscriber]

    assert_equal!(dlq[:topic], Subscriber.topic(), "перечитывание стоит на топике источника")
    assert_equal!(dlq[:from_message], source[:from_message], "from_message перечитывания — тот же")
    assert_equal!(dlq[:on_message], source[:on_message], "on_message перечитывания — тот же")

    if dlq[:name] == source[:name], do: raise("подписчик перечитывания делит имя с источником")

    {Core.Mq.Dlq.Reader, reader} = dlq_topic[:reader]

    assert_equal!(reader[:subscriber_name], Subscriber.subscriber_name(), "namespace DLQ один у компонента")
    assert_equal!(reader[:topic], Core.Mq.Topic.new!(Subscriber.topic()), "читатель DLQ на топике источника")
    assert_equal!(reader[:name], DlqSupervisor.reader_name(), "читатель DLQ — процесс дерева")

    {Core.Mq.Dlq.Writer, rewriter} = DlqSupervisor.opts()[:dlq_writer]
    {Core.Mq.Dlq.Writer, source_writer} = ProjectIngest.Source.Supervisor.opts()[:dlq_writer]

    assert_equal!(
      rewriter[:subscriber_name],
      source_writer[:subscriber_name],
      "DLQ-writer перечитывания пишет в тот же namespace"
    )

    if rewriter[:name] == source_writer[:name], do: raise("DLQ-writer перечитывания делит имя с источником")

    assert_equal!(
      DlqSupervisor.dlq_readers(),
      [%{component: "mq_reader:ingest-dlq:#{Subscriber.topic()}", name: DlqSupervisor.reader_name()}],
      "DLQ-читатели дерева перечитывания"
    )
  end

  defp check_prom_ex! do
    plugins = Map.new(ProjectApp.PromEx.plugins())

    for module <- [Core.Outbox.PromEx, Core.Mq.PromEx, Core.Es.PromEx, Core.Cache.PromEx, Core.Workers.PromEx] do
      if not Map.has_key?(plugins, module), do: raise("нет плагина PromEx #{inspect(module)}")
    end

    mq = plugins[Core.Mq.PromEx]

    assert_equal!(mq[:dlq_repo], Project.Infra.DAO, "dlq_repo плагина Core.Mq.PromEx")
    assert_equal!(mq[:stream_readers], {ProjectApp.PromEx.Mq, :stream_readers, []}, "провайдер stream_readers")
    assert_equal!(mq[:kafka_readers], {ProjectApp.PromEx.Mq, :kafka_readers, []}, "провайдер kafka_readers")
    assert_equal!(mq[:dlq_readers], {ProjectApp.PromEx.Mq, :dlq_readers, []}, "провайдер dlq_readers")

    es = plugins[Core.Es.PromEx]

    assert_equal!(es[:projections], {ProjectApp.Application, :projection_opts, []}, "провайдер projections")
    assert_equal!(es[:processes], {ProjectApp.Application, :processes, []}, "провайдер processes")

    assert_equal!(
      plugins[Core.Workers.PromEx][:watch],
      {ProjectApp.Application, :watch_list, []},
      "провайдер watch"
    )

    assert_equal!(
      plugins[Core.Cache.PromEx][:sizes],
      {ProjectApp.PromEx.Caches, :sizes, []},
      "провайдер sizes плагина Core.Cache.PromEx"
    )

    assert_cache_sizes!()

    for {plugin, provider, list} <- [
          {ProjectApp.PromEx.Mq, :stream_readers, ProjectApp.PromEx.Mq.stream_readers()},
          {ProjectApp.PromEx.Mq, :kafka_readers, ProjectApp.PromEx.Mq.kafka_readers()},
          {ProjectApp.PromEx.Mq, :dlq_readers, ProjectApp.PromEx.Mq.dlq_readers()}
        ] do
      contexts = Enum.flat_map(ProjectApp.contexts(), &apply(&1, provider, []))

      expected =
        contexts ++
          apply(ProjectIngest.Source.Supervisor, provider, []) ++
          dlq_readers(provider)

      assert_equal!(list, expected, "#{plugin}.#{provider}/0 совпадает с деревьями")
    end
  end

  defp dlq_readers(:dlq_readers), do: ProjectIngest.Dlq.Supervisor.dlq_readers()
  defp dlq_readers(_provider), do: []

  # Провайдер размеров обязан публиковать событие, а не молчать: имена — из `caches/0`
  # контекстов, метка — та же, что в событиях обращений фасада.
  defp assert_cache_sizes! do
    caches = Enum.flat_map(ProjectApp.contexts(), & &1.caches())
    expected = caches |> Enum.map(&inspect/1) |> Enum.sort()
    sizes = ProjectApp.PromEx.Caches.sizes()

    assert_equal!(Enum.sort(Enum.map(sizes, & &1.cache)), expected, "sizes плагина совпадают с caches/0")

    for %{cache: cache, size: size} <- sizes do
      if not is_integer(size) or size < 0, do: raise("размер кеша #{cache} не число: #{inspect(size)}")
    end

    handler = "reference-check-cache-size"
    :ok = :telemetry.attach(handler, @cache_size_event, &__MODULE__.handle_cache_size/4, self())

    try do
      :ok = Core.Cache.PromEx.execute_size_metrics({ProjectApp.PromEx.Caches, :sizes, []})
      for cache <- expected, do: await_cache_size!(cache)
    after
      :telemetry.detach(handler)
    end
  end

  defp await_cache_size!(cache) do
    receive do
      {:cache_size, ^cache, value} when is_integer(value) and value >= 0 -> :ok
    after
      2_000 -> raise("gauge cache_size не опубликован для #{cache}")
    end
  end

  @doc false
  @spec handle_cache_size([atom()], map(), map(), pid()) :: :ok

  def handle_cache_size(_event, measurements, metadata, pid) do
    send(pid, {:cache_size, metadata.cache, measurements.value})
  end

  defp check_subscribers! do
    ingest = ProjectIngest.Source.Supervisor.subscribers()
    assert_equal!(ingest, [ProjectIngest.Source.Subscriber.opts()], "подписчики источника")

    assert_equal!(
      Enum.map(topic_subscribers(ProjectIngest.Source.Supervisor.opts()), &Keyword.delete(&1, :context_factory)),
      ingest,
      "дерево источника берёт subscribers/0"
    )

    reaction = Project.Domain.Orders.Order.Reaction.Supervisor.subscribers()
    assert_equal!(reaction, [Project.Domain.Orders.Order.Reaction.Subscriber.opts()], "подписчики реакции")

    assert_equal!(
      Enum.map(
        topic_subscribers(Project.Domain.Orders.Order.Reaction.Supervisor.opts()),
        &Keyword.delete(&1, :context_factory)
      ),
      reaction,
      "дерево реакции берёт subscribers/0"
    )
  end

  defp topic_subscribers(opts), do: Enum.map(opts[:topics], & &1[:subscriber])

  # Tagged-окружение: читатель источника — адаптер выбранного брокера, списки дерева,
  # подписчика и провайдера PromEx непусты и совпадают. В обычной сборке проверки нет.
  defp check_tagged_readers! do
    case ProjectApp.Application.broker() do
      nil -> :ok
      broker -> assert_tagged_readers!(broker)
    end
  end

  defp assert_tagged_readers!(broker) do
    [topic] = ProjectIngest.Source.Supervisor.opts()[:topics]
    {module, _opts} = topic[:reader]

    assert_equal!(module, reader_module(broker), "читатель источника — адаптер #{broker}")

    readers = readers(ProjectIngest.Source.Supervisor, broker)
    if readers == [], do: raise("tagged #{broker}: читатели дерева пусты")

    assert_equal!(readers, readers(SubscriberSupervisor, broker), "список дерева подписчиков")

    assert_equal!(
      readers(ProjectIngest.Source.Supervisor, other_broker(broker)),
      [],
      "читателей другого брокера нет"
    )

    expected = Enum.flat_map(ProjectApp.contexts(), &readers(&1, broker)) ++ readers

    assert_equal!(readers(ProjectApp.PromEx.Mq, broker), expected, "провайдер PromEx совпадает с деревом")

    for %{name: name} <- readers do
      if GenServer.whereis(name) == nil, do: raise("tagged #{broker}: читатель #{inspect(name)} не зарегистрирован")
    end

    IO.puts("reference-check: tagged #{broker}: readers=#{length(readers)}")
  end

  defp reader_module(:rabbit_stream), do: Core.Mq.Stream.Reader
  defp reader_module(:kafka), do: Core.Mq.Kafka.Reader

  defp reader_fun(:rabbit_stream), do: :stream_readers
  defp reader_fun(:kafka), do: :kafka_readers

  defp other_broker(:rabbit_stream), do: :kafka
  defp other_broker(:kafka), do: :rabbit_stream

  # У супервизора подписчиков `stream_readers/0` и `kafka_readers/0` принимают опции дерева,
  # у источника и провайдера PromEx — без аргументов.
  defp readers(SubscriberSupervisor, broker),
    do: apply(SubscriberSupervisor, reader_fun(broker), [ProjectIngest.Source.Supervisor.opts()])

  defp readers(module, broker), do: apply(module, reader_fun(broker), [])

  defp stop_application! do
    watch = ProjectApp.Application.watch_list()

    :ok = Application.stop(:project)

    if Process.whereis(ProjectApp.Supervisor) != nil, do: raise("ProjectApp.Supervisor жив после остановки приложения")

    for %{name: name} <- watch do
      if GenServer.whereis(name) != nil, do: raise("процесс из watch_list жив после остановки: #{inspect(name)}")
    end

    for name <- [
          ProjectIngest.Source.Supervisor,
          ProjectIngest.Dlq.Supervisor,
          ProjectIngest.Source.Supervisor.reader_name(),
          ProjectIngest.Source.Subscriber,
          ProjectIngest.Dlq.Supervisor.reader_name(),
          ProjectIngest.Dlq.Supervisor.subscriber_name()
        ] do
      if Process.whereis(name) != nil, do: raise("процесс источника жив после остановки: #{inspect(name)}")
    end
  end

  defp profile_fun("app-crud"), do: &check_crud_scenario!/0
  defp profile_fun("app-es"), do: &check_es_scenario!/0
  defp profile_fun("app-integration"), do: &check_integration_scenario!/0

  defp started_children do
    ProjectApp.Supervisor
    |> Supervisor.which_children()
    |> Enum.reverse()
  end

  # `:ignore` ребёнка (`enabled: false`) виден в `which_children/1` с `pid: :undefined`.
  defp running?(children, child) do
    case List.keyfind(children, child, 0) do
      {^child, pid, :supervisor, _modules} when is_pid(pid) -> true
      _not_started -> false
    end
  end

  defp check_crud_scenario! do
    alias Project.Domain.Inventory.Item
    alias Project.Domain.Inventory.Item.Client.Usecases

    context = Project.ContextFactory.system()

    {:ok, %Item{id: id, version: %Core.Version{value: 1}}} = Usecases.create(Item.Name.new!("Виджет"), context)
    {:ok, %Item.View{name: "Виджет", version: 1, status: "active"}} = Usecases.get(id, context)
    {:ok, %Item{version: %Core.Version{value: 2}}} = Usecases.rename(id, Item.Name.new!("Гаджет"), context)
    {:ok, %Item.View{name: "Гаджет", version: 2}} = Usecases.get(id, context)
  end

  defp check_es_scenario! do
    alias Core.Version
    alias Project.Domain.Orders.Order
    alias Project.Domain.Orders.Order.Client.Usecases, as: OrderUsecases
    alias Project.Domain.Orders.Shipment
    alias Project.Domain.Orders.Shipment.Client.Usecases, as: ShipmentUsecases

    context = Project.ContextFactory.system()
    id = Order.ID.new()
    started = System.monotonic_time(:millisecond)

    {:ok, {:projected, ^id, %Version{value: 1}}} =
      OrderUsecases.place(id, Order.Item.new!("Виджет"), context, wait: 5_000)

    [%Order.Event.Placed{payload: %Order.Event.Placed.Payload{item: item}}] =
      Core.Es.Store.Test.events!(Order.Event.Codec, id)

    assert_equal!(Order.Item.value(item), "Виджет", "событие order.placed в хранилище")
    assert_equal!(outbox_statuses(Order.Outbox.topic()), ["new"], "outbox: запись ждёт доставки")

    :ok =
      Core.Outbox.Test.drain(Order.Reaction.Supervisor.subscribers(),
        context_factory: &Project.ContextFactory.system/0
      )

    {:ok, %Shipment.View{order_id: order_id, item: "Виджет", status: "pending"}} =
      ShipmentUsecases.get_by_order(id, context)

    assert_equal!(order_id, Core.Prim.unwrap(id), "отгрузка заведена по заказу")
    assert_equal!(outbox_statuses(Order.Outbox.topic()), ["published"], "outbox: запись опубликована")

    :ok = Order.Projection.await(Order, id, 5_000)

    {:ok, %Order.View{version: 1, item: "Виджет", status: "placed"}} = OrderUsecases.get(id, context)

    :ok =
      Core.Outbox.Test.drain(Order.Reaction.Supervisor.subscribers(),
        context_factory: &Project.ContextFactory.system/0
      )

    assert_equal!(Core.Outbox.Test.dead_letters(self()), [], "мёртвых писем нет")
    assert_equal!(shipment_count(), 1, "повторный drain не завёл вторую отгрузку")

    cache_elapsed = check_order_index_cache!(id, context)

    elapsed = System.monotonic_time(:millisecond) - started

    IO.puts(
      "reference-check: app-es: order=#{Core.Prim.unwrap(id)} shipment=#{Core.Prim.unwrap(id)} " <>
        "cache_ms=#{cache_elapsed} elapsed_ms=#{elapsed}"
    )
  end

  # Кеш read-модели индекса: промах → попадание → команда меняет заказ → фасад отдаёт старое
  # значение → инвалидатор ждёт проекцию сам (`drain` без `Projection.await` перед ним) → свежее.
  defp check_order_index_cache!(id, context) do
    alias Core.Outbox.Test
    alias Core.Version
    alias Project.Domain.Orders.Order

    cache = Index.ReadRepo.Cached
    handler = "reference-check-cache"

    # Проекция индекса ни одной командой не ожидается: первую строку читает сценарий.
    :ok = Index.Projection.await(Order, id, 5_000)

    # ItemChanged не должен сбрасывать статус, записанный read-моделью, — выставляем отличный.
    id_binary = Ecto.UUID.dump!(Core.Prim.unwrap(id))
    %{num_rows: 1} = DAO.query!("UPDATE order_index SET status = 'confirmed' WHERE id = $1", [id_binary])
    :ok = cache.invalidate_all()

    :ok =
      :telemetry.attach_many(
        handler,
        [Core.Cache.Telemetry.request_event(), Core.Cache.Telemetry.invalidation_event()],
        &__MODULE__.handle_cache/4,
        self()
      )

    started = System.monotonic_time(:millisecond)

    try do
      {:ok, %Index.View{item: "Виджет", version: 1, status: "confirmed"}} = cache.get(id, :current, context)
      await_cache_event!(Core.Cache.Telemetry.request_event(), :miss)

      {:ok, %Index.View{item: "Виджет", status: "confirmed"}} = cache.get(id, :current, context)
      await_cache_event!(Core.Cache.Telemetry.request_event(), :hit)

      assert_equal!(
        Application.get_env(:project, Index.ReadRepo),
        cache,
        "реализация Index.ReadRepo подменена на .Cached"
      )

      {:ok, {:projected, ^id, %Version{value: 2}}} =
        Order.Client.Usecases.change_item(id, Order.Item.new!("Гаджет"), context, wait: 5_000)

      {:ok, %Index.View{item: "Виджет", version: 1, status: "confirmed"}} =
        cache.get(id, :current, context)

      await_cache_event!(Core.Cache.Telemetry.request_event(), :hit)

      :ok = Test.drain(invalidator_subscribers(), context_factory: &Project.ContextFactory.system/0)

      assert_equal!(Test.dead_letters(self()), [], "мёртвых писем инвалидатора нет")
      await_cache_event!(Core.Cache.Telemetry.invalidation_event(), :invalidated)

      {:ok, %Index.View{item: "Гаджет", version: 2, status: "confirmed"}} =
        cache.get(id, :current, context)

      await_cache_event!(Core.Cache.Telemetry.request_event(), :miss)
    after
      :telemetry.detach(handler)
    end

    System.monotonic_time(:millisecond) - started
  end

  defp invalidator_subscribers do
    Enum.map(Index.ReadRepo.Invalidator.topics(), fn {topic, _opts} ->
      [
        name: Index.ReadRepo.Invalidator,
        topic: topic,
        from_message: &Index.ReadRepo.Invalidator.from_message/1,
        on_message: &Index.ReadRepo.Invalidator.on_message/3
      ]
    end)
  end

  defp await_cache_event!(event, result) do
    receive do
      {:cache_event, ^event, %{count: 1}, %{cache: _cache, result: ^result}} ->
        :ok
    after
      2_000 -> raise("событие #{inspect(event)} с исходом #{inspect(result)} не опубликовано")
    end
  end

  @doc false
  @spec handle_cache([atom()], map(), map(), pid()) :: :ok

  def handle_cache(event, measurements, metadata, pid) do
    send(pid, {:cache_event, event, measurements, metadata})
  end

  defp check_integration_scenario! do
    alias Core.Error
    alias Core.PubSub.MqSubscriberReliable
    alias Project.Domain.Orders.Order
    alias Project.Domain.Orders.Order.Client.Usecases, as: OrderUsecases
    alias Project.Domain.Orders.Shipment
    alias Project.Domain.Orders.Shipment.Client.Usecases, as: ShipmentUsecases
    alias ProjectIngest.Source.Parser
    alias ProjectIngest.Source.Subscriber
    alias ProjectIngest.Source.Supervisor, as: IngestSupervisor
    alias ProjectTest.SourceReader

    context = Project.ContextFactory.system()
    reader = IngestSupervisor.reader_name()
    id = Order.ID.new()

    :ok = SourceReader.push(reader, ingest_message(id, "Виджет"))

    assert_equal!(
      :processed,
      MqSubscriberReliable.run_once(Subscriber.opts()[:name]),
      "валидная внешняя запись обработана"
    )

    [%Order.Event.Placed{payload: %Order.Event.Placed.Payload{item: item}}] =
      Core.Es.Store.Test.events!(Order.Event.Codec, id)

    assert_equal!(Order.Item.value(item), "Виджет", "внешняя запись стала событием order.placed")
    assert_equal!(new_outbox_count(Order.Outbox.topic()), 1, "внешняя запись оставила одну запись outbox")

    :ok =
      Core.Outbox.Test.drain(Order.Reaction.Supervisor.subscribers(),
        context_factory: &Project.ContextFactory.system/0
      )

    {:ok, %Shipment.View{order_id: order_id, item: "Виджет"}} = ShipmentUsecases.get_by_order(id, context)
    assert_equal!(order_id, Core.Prim.unwrap(id), "outbox-цепочка завела отгрузку")

    :ok = Order.Projection.await(Order, id, 5_000)
    {:ok, %Order.View{item: "Виджет", status: "placed"}} = OrderUsecases.get(id, context)

    invalid = ingest_message(~s({"order_id": "not-a-uuid", "item": "Виджет"}))

    {:reject, %Error{kind: :domain, ns: :ingest, code: :invalid_record} = error} =
      Parser.from_message(invalid)

    outbox_before = outbox_count()
    :ok = SourceReader.push(reader, invalid)

    assert_equal!(
      :dlq,
      MqSubscriberReliable.run_once(Subscriber.opts()[:name]),
      "невалидная запись — отказ входа в DLQ, а не доменная ошибка агрегата"
    )

    assert_equal!(outbox_count(), outbox_before, "невалидная запись не оставила outbox")

    [%{status: "dead", reason: "rejected"}] = dlq_rows(Subscriber.subscriber_name())

    IO.puts(
      "reference-check: app-integration: order=#{Core.Prim.unwrap(id)} " <>
        "source=#{Subscriber.topic()} reject=#{error.code}"
    )
  end

  # Отклонённая запись внешнего входа: причина и позиция источника сохранены, возврат идёт
  # release-задачей, перечитывание — тем же обработчиком в отдельном подписчике, а gauge
  # `dlq_reader_pending` публикуется для живого DLQ-читателя дерева.
  defp check_postgres_dlq! do
    alias Core.Error
    alias Core.PubSub.MqSubscriberReliable
    alias Project.Domain.Orders.Order
    alias Project.Domain.Orders.Order.Client.Usecases, as: OrderUsecases
    alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
    alias ProjectIngest.Source.Parser
    alias ProjectIngest.Source.Subscriber
    alias ProjectIngest.Source.Supervisor, as: IngestSupervisor
    alias ProjectTest.SourceReader

    namespace = Subscriber.subscriber_name()
    topic = Core.Mq.Topic.new!(Subscriber.topic())

    clear_dlq!(namespace)
    assert_equal!(dlq_rows(namespace), [], "mq_dlq namespace пуст перед сценарием")

    body = ~s({"order_id": "not-a-uuid", "item": "Виджет"})
    message = dlq_message(body, 2, 41)
    {:reject, %Error{kind: :domain, ns: :ingest} = error} = Parser.from_message(message)

    :ok = SourceReader.push(IngestSupervisor.reader_name(), message)

    assert_equal!(
      :dlq,
      MqSubscriberReliable.run_once(Subscriber.opts()[:name]),
      "отклонённая запись ушла в DLQ, а не осталась в источнике"
    )

    [dead] = dlq_rows(namespace)
    assert_equal!(dead.status, "dead", "строка DLQ ждёт оператора")
    assert_equal!(dead.reason, "rejected", "причина выброса — отказ, а не исчерпание попыток")
    assert_equal!(dead.error, Error.format_chain(error), "ошибка входа сохранена строкой DLQ")
    assert_equal!({dead.source_partition, dead.source_offset}, {2, 41}, "позиция источника сохранена")
    assert_equal!(dead.body, body, "тело исходной записи сохранено")
    assert_equal!(dead.attempts, 1, "отказ не расходует max_attempts")
    assert_equal!(dead.subscriber, Core.Prim.unwrap(namespace), "DLQ пишется под namespace входа")

    :ok = ProjectApp.Release.dlq_requeue({:topic, topic})
    assert_equal!(dlq_statuses(namespace), ["requeued"], "release-задача вернула запись в обработку")

    assert_equal!(
      :dlq,
      MqSubscriberReliable.run_once(DlqSupervisor.subscriber_name()),
      "перечитывание идёт тем же обработчиком и снова отклоняет запись"
    )

    [processed, rejected] = dlq_rows(namespace)
    assert_equal!(processed.status, "processed", "прежняя строка закоммичена перечитыванием")
    assert_equal!(rejected.status, "dead", "повторный отказ — новая строка dead")
    assert_equal!(rejected.reason, "rejected", "повторный отказ сохранил причину")
    assert_equal!({rejected.source_partition, rejected.source_offset}, {2, 41}, "позиция пережила перечитывание")

    # Успешный возврат: запись кладётся в DLQ тем же writer'ом, что пишет выбросы, возвращается
    # release-задачей по id и перечитывается — заказ создаётся.
    id = Order.ID.new()
    valid = dlq_message(record(id, "Возвращённый виджет"), 3, 99, %{"x-dlq-reason" => "rejected"})
    :ok = Core.Mq.Dlq.Writer.put(IngestSupervisor.dlq_writer_name(), valid)

    %{status: "dead", reason: "rejected", id: valid_id} = List.last(dlq_rows(namespace))

    :ok = ProjectApp.Release.dlq_requeue([valid_id])

    assert_equal!(
      :processed,
      MqSubscriberReliable.run_once(DlqSupervisor.subscriber_name()),
      "валидная запись перечитана тем же обработчиком"
    )

    [%Order.Event.Placed{}] = Core.Es.Store.Test.events!(Order.Event.Codec, id)
    assert_equal!(List.last(dlq_rows(namespace)).status, "processed", "успешный возврат закоммичен")

    :ok = Order.Projection.await(Order, id, 5_000)

    {:ok, %Order.View{item: "Возвращённый виджет"}} =
      OrderUsecases.get(id, Project.ContextFactory.system())

    check_dlq_reader_gauge!()

    IO.puts(
      "reference-check: postgres dlq: subscriber=#{Core.Prim.unwrap(namespace)} topic=#{Subscriber.topic()} " <>
        "reason=#{dead.reason} offset=#{inspect({dead.source_partition, dead.source_offset})} " <>
        "statuses=#{inspect(dlq_statuses(namespace))}"
    )
  end

  defp check_dlq_reader_gauge! do
    alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor

    readers = ProjectApp.PromEx.Mq.dlq_readers()

    if readers == [], do: raise("dlq_readers провайдера пуст: DLQ-читатель не объявлен деревом")

    assert_equal!(
      readers,
      ProjectIngest.Source.Supervisor.dlq_readers() ++ DlqSupervisor.dlq_readers(),
      "провайдер dlq_readers совпадает с деревьями"
    )

    [%{name: reader}] = readers
    assert_equal!(reader, DlqSupervisor.reader_name(), "DLQ-читатель дерева перечитывания")

    handler = "reference-check-dlq-reader"
    owner = self()

    :ok =
      :telemetry.attach(
        handler,
        @dlq_pending_event,
        &__MODULE__.handle_dlq_pending/4,
        owner
      )

    try do
      :ok = Core.Mq.PromEx.execute_dlq_reader_metrics({ProjectApp.PromEx.Mq, :dlq_readers, []})
      assert_dlq_pending_event!()
    after
      :telemetry.detach(handler)
    end
  end

  defp assert_dlq_pending_event! do
    receive do
      {:dlq_pending, %{value: value}, %{component: "mq_reader:ingest-dlq:ingest.orders"}} when value in 0..1 ->
        :ok
    after
      1_000 -> raise("gauge dlq_reader_pending не опубликован для DLQ-читателя")
    end
  end

  @doc false
  @spec handle_dlq_pending([atom()], map(), map(), pid()) :: :ok

  def handle_dlq_pending(_event, measurements, metadata, pid) do
    send(pid, {:dlq_pending, measurements, metadata})
  end

  defp ingest_message(id, item), do: ingest_message(record(id, item))

  defp record(id, item), do: Jason.encode!(%{"order_id" => Core.Prim.unwrap(id), "item" => item})

  defp ingest_message(body) when is_binary(body), do: dlq_message(body, nil, nil)

  defp dlq_message(body, partition, offset), do: dlq_message(body, partition, offset, %{})

  defp dlq_message(body, partition, offset, headers) do
    topic = Core.Mq.Topic.new!(ProjectIngest.Source.Subscriber.topic())

    position =
      if is_nil(partition) and is_nil(offset),
        do: nil,
        else: %Core.Mq.Position{partition: partition, offset: offset}

    {:ok, message} = Core.Mq.Message.new(topic, headers, body, nil, position)
    message
  end

  # ===== tagged-брокеры =====

  # Внешняя запись публикуется публичным адаптером writer'а, а не внутренним API: сценарий
  # проходит тот же провод, что приложение. Заказ создаёт живой читатель источника, поэтому
  # проверяется фактическая цепочка «брокер → подписчик → usecase».
  defp check_tagged_source!(tag) do
    alias Project.Domain.Orders.Order
    alias Project.Domain.Orders.Order.Client.Usecases, as: OrderUsecases

    context = Project.ContextFactory.system()
    id = Order.ID.new()

    :ok = publish_external!(tag, id, "Виджет")

    events = await_order_events!(Order.Event.Codec, id, @tagged_timeout_ms)

    [%Order.Event.Placed{payload: %Order.Event.Placed.Payload{item: item}}] = events
    assert_equal!(Order.Item.value(item), "Виджет", "внешняя запись стала order.placed")

    if new_outbox_count(Order.Outbox.topic()) < 1, do: raise("tagged: внешняя запись не оставила outbox")

    :ok = Order.Projection.await(Order, id, 5_000)
    {:ok, %Order.View{item: "Виджет", status: "placed"}} = OrderUsecases.get(id, context)

    IO.puts("reference-check: tagged #{tag}: order=#{Core.Prim.unwrap(id)}")
  end

  # Живой вариант Postgres DLQ: невалидная запись идёт через `Core.Mq.Stream.Writer`, отказ
  # источника пишет строку `dead` с позицией брокера, release-задача возвращает её, а дерево
  # перечитывания в фоне снова отклоняет запись и пишет новую строку.
  defp check_tagged_dlq! do
    alias ProjectIngest.Source.Subscriber
    alias ProjectIngest.Source.Supervisor, as: IngestSupervisor

    namespace = Subscriber.subscriber_name()
    topic = Core.Mq.Topic.new!(Subscriber.topic())
    body = ~s({"order_id": "not-a-uuid", "item": "Виджет"})

    :ok = publish_message!("dlq", ingest_message(body))

    dead = await_dlq_dead!(namespace, System.monotonic_time(:millisecond) + @tagged_timeout_ms)

    assert_equal!(dead.reason, "rejected", "живой источник сохранил причину выброса")

    if not String.contains?(dead.error, "Запись источника не разобрана"),
      do: raise("живой отказ входа не сохранён в DLQ: #{inspect(dead.error)}")

    assert_equal!(dead.body, body, "тело исходной записи сохранено")
    if not is_integer(dead.source_offset), do: raise("позиция живой записи не сохранена: #{inspect(dead)}")

    :ok = ProjectApp.Release.dlq_requeue({:topic, topic})

    rejected = await_dlq_rewrite!(namespace, System.monotonic_time(:millisecond) + @tagged_timeout_ms)

    assert_equal!(rejected.reason, "rejected", "живое перечитывание снова отклонило запись")

    IO.puts(
      "reference-check: tagged dlq: subscriber=#{Core.Prim.unwrap(namespace)} topic=#{Subscriber.topic()} " <>
        "offset=#{inspect({dead.source_partition, dead.source_offset})} " <>
        "statuses=#{inspect(dlq_statuses(namespace))} reader=#{inspect(IngestSupervisor.dlq_readers())}"
    )
  end

  defp await_dlq_dead!(namespace, deadline) do
    case dlq_rows(namespace) do
      [%{status: "dead"} = dead | _rest] ->
        dead

      rows ->
        if System.monotonic_time(:millisecond) >= deadline,
          do: raise("tagged dlq: живой источник не записал строку dead: #{inspect(rows)}")

        Process.sleep(50)
        await_dlq_dead!(namespace, deadline)
    end
  end

  defp await_dlq_rewrite!(namespace, deadline) do
    case dlq_rows(namespace) do
      [%{status: "processed"}, %{status: "dead"} = rejected | _rest] ->
        rejected

      rows ->
        if System.monotonic_time(:millisecond) >= deadline,
          do: raise("tagged dlq: дерево перечитывания не вернуло запись в обработку: #{inspect(rows)}")

        Process.sleep(100)
        await_dlq_rewrite!(namespace, deadline)
    end
  end

  defp publish_external!(tag, id, item), do: publish_message!(tag, ingest_message(id, item))

  defp publish_message!("dlq", message), do: publish_message!("rabbit_stream", message)

  defp publish_message!("rabbit_stream", message) do
    {:ok, writer} =
      Core.Mq.Stream.Writer.start_link(
        connection: Core.Mq.Stream.Connection,
        reference_prefix: "reference-check"
      )

    try do
      Core.Mq.Stream.Writer.put(writer, message)
    after
      GenServer.stop(writer)
    end
  end

  # `apply/3` — потому что в `:stream`/`:check` модуля Kafka нет: вызов по имени дал бы
  # предупреждение компилятора о несуществующем модуле.
  defp publish_message!("kafka", message) do
    apply(Core.Mq.Kafka.Writer, :put, [ProjectApp.Application.kafka_client(), message])
  end

  defp await_order_events!(event_codec, id, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_await_order_events!(event_codec, id, deadline)
  end

  defp do_await_order_events!(event_codec, id, deadline) do
    case Core.Es.Store.Test.events!(event_codec, id) do
      [] ->
        if System.monotonic_time(:millisecond) >= deadline,
          do: raise("tagged: живой читатель не создал заказ за #{@tagged_timeout_ms} мс")

        Process.sleep(50)
        do_await_order_events!(event_codec, id, deadline)

      events ->
        events
    end
  end

  # ===== failover outbox =====

  # Ручной перенос активного поллера по runbook (`docs/rules/app/14-events-outbox.md`,
  # «Ручной failover поллера»): старый владелец остановлен, новый продолжил доставку без
  # `requeue`, порядок сохранён, второй поллер не поднялся. RTO — факт сценария, а не
  # универсальный порог: reference его печатает, порог остаётся решением приложения.
  defp check_outbox_failover! do
    alias Core.Outbox

    repo = Core.Config.outbox_repo()
    context = Project.ContextFactory.system()
    topic = Outbox.Topic.new!(@failover_topic)

    prepare_failover_outbox!()
    :ok = repo.append(failover_records!(topic), context)

    oldest_before = repo.oldest_age_seconds(:new)

    {:ok, _old_supervisor} = Core.Outbox.Supervisor.start_link(failover_opts(100))
    old_pids = failover_pids!()

    old_seqs =
      receive_failover_batch!(5_000, "старый владелец не начал публикацию")
      |> Enum.map(&failover_seq/1)

    :ok = Supervisor.stop(Core.Outbox.Supervisor)
    old_seqs = old_seqs ++ drain_failover_seqs()
    assert_processes_stopped!(old_pids, "старый владелец")

    t0 = System.monotonic_time(:millisecond)
    {:ok, new_supervisor} = Core.Outbox.Supervisor.start_link(failover_opts(0))
    new_pids = failover_pids!()
    {new_seqs, rto} = await_failover_seqs!(t0, old_seqs)

    seqs = old_seqs ++ new_seqs
    assert_failover_order!(seqs)
    assert_single_poller!(new_supervisor)

    rows = await_failover_published!(System.monotonic_time(:millisecond) + 2_000)
    assert_failover_rows!(rows)

    queue = repo.queue_counts()
    assert_equal!(Map.get(queue, :failed, 0), 0, "в очереди нет :failed: requeue_failed не нужен")

    if rto > @failover_rto_limit_ms do
      raise "failover outbox: RTO=#{rto} мс превышает предел сценария #{@failover_rto_limit_ms} мс — " <>
              "нужен отдельный ADR о lease/leader election с fencing"
    end

    IO.puts(
      "reference-check: failover outbox: rto_ms=#{rto} records=#{@failover_count} " <>
        "old_published=#{length(old_seqs)} new_published=#{length(new_seqs)} " <>
        "batch_size=#{@failover_batch_size} lock_duration_seconds=#{@failover_lock_duration_seconds} " <>
        "idle_min_ms=#{@failover_idle_min_ms} poll_interval_ms=#{@failover_poll_interval_ms} " <>
        "oldest_age_seconds_new=#{inspect(oldest_before)}"
    )

    :ok = Supervisor.stop(Core.Outbox.Supervisor)
    assert_processes_stopped!(new_pids, "новый владелец")
  end

  defp prepare_failover_outbox! do
    _ = DAO.query!("DELETE FROM outbox WHERE topic = $1", [@failover_topic])
    :ok
  end

  defp failover_records!(topic) do
    base = DateTime.utc_now()
    key = Core.Outbox.Key.new!("reference-failover")
    name = Core.Outbox.Name.new!("reference-failover")

    for seq <- 1..@failover_count do
      {:ok, record} =
        Core.Outbox.Record.new(
          topic,
          key,
          name,
          %{"seq" => seq},
          %{"seq" => Integer.to_string(seq)},
          Core.Outbox.CreatedAt.new!(DateTime.add(base, seq, :millisecond))
        )

      record
    end
  end

  defp failover_opts(writer_delay_ms) do
    [
      enabled: true,
      cluster_query: nil,
      pollers: [
        [
          name: @failover_poller,
          label: "reference",
          topics: {:only, [@failover_topic]},
          writer: {@failover_writer, name: @failover_writer, owner: self(), delay_ms: writer_delay_ms}
        ]
      ],
      batch_size: @failover_batch_size,
      idle_min_ms: @failover_idle_min_ms,
      poll_interval_ms: @failover_poll_interval_ms,
      lock_duration_seconds: @failover_lock_duration_seconds,
      max_attempts: 10,
      published_ttl_seconds: 3_600,
      cleaner_interval_ms: 3_600_000,
      context_factory: &Project.ContextFactory.system/0
    ]
  end

  defp failover_pids! do
    for name <- [Core.Outbox.Supervisor, @failover_writer, @failover_poller, Core.Outbox.Cleaner] do
      case Process.whereis(name) do
        nil -> raise "failover outbox: процесс #{inspect(name)} не запущен"
        pid -> {name, pid}
      end
    end
  end

  defp receive_failover_batch!(timeout, label) do
    receive do
      {@failover_published_tag, @failover_writer, messages} -> messages
    after
      timeout -> raise "failover outbox: #{label}"
    end
  end

  defp drain_failover_seqs do
    receive do
      {@failover_published_tag, @failover_writer, messages} ->
        Enum.map(messages, &failover_seq/1) ++ drain_failover_seqs()
    after
      0 -> []
    end
  end

  defp await_failover_seqs!(t0, delivered) do
    do_await_failover_seqs!(t0, t0 + @failover_timeout_ms, nil, delivered, [])
  end

  defp do_await_failover_seqs!(t0, deadline, first_at, delivered, acc) do
    timeout = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {@failover_published_tag, @failover_writer, messages} ->
        now = System.monotonic_time(:millisecond)
        first_at = first_at || now
        acc = acc ++ Enum.map(messages, &failover_seq/1)

        if length(delivered) + length(acc) >= @failover_count do
          {acc, first_at - t0}
        else
          do_await_failover_seqs!(t0, deadline, first_at, delivered, acc)
        end
    after
      timeout ->
        published = length(delivered) + length(acc)

        raise "failover outbox: за #{@failover_timeout_ms} мс новый владелец опубликовал " <>
                "#{published} из #{@failover_count} записей (seq=#{inspect(acc)}) — " <>
                "ручной перенос не уложился в предел сценария, нужен отдельный ADR о lease/leader election"
    end
  end

  defp failover_seq(%Core.Mq.Message{body: body}) do
    %{"seq" => seq} = Jason.decode!(body)
    seq
  end

  defp assert_failover_order!(seqs) do
    expected = Enum.to_list(1..@failover_count)

    if seqs != expected do
      raise "failover outbox: порядок нарушен: #{inspect(seqs)}, ожидалась непрерывная " <>
              "возрастающая последовательность #{inspect(expected)} — нужен отдельный ADR о lease/leader " <>
              "election с fencing"
    end
  end

  defp assert_single_poller!(supervisor) do
    assert_equal!(Process.whereis(Core.Outbox.Supervisor), supervisor, "дерево очереди на ноде одно")

    case Core.Outbox.Supervisor.start_link(failover_opts(0)) do
      {:error, {:already_started, ^supervisor}} -> :ok
      other -> raise "failover outbox: второй поллер поднялся или отказ другой формы: #{inspect(other)}"
    end

    children = Supervisor.which_children(supervisor)

    for id <- [@failover_writer, @failover_poller, Core.Outbox.Cleaner] do
      count = Enum.count(children, fn {child_id, _pid, _type, _modules} -> child_id == id end)
      assert_equal!(count, 1, "ребёнок #{inspect(id)} — один")
    end
  end

  defp await_failover_published!(deadline) do
    rows = failover_rows()

    if length(rows) == @failover_count and Enum.all?(rows, fn [status, _attempts, _errors] -> status == "published" end) do
      rows
    else
      if System.monotonic_time(:millisecond) >= deadline,
        do: raise("failover outbox: записи не опубликованы: #{inspect(rows)}")

      Process.sleep(10)
      await_failover_published!(deadline)
    end
  end

  defp failover_rows do
    %{rows: rows} =
      DAO.query!(
        "SELECT status, attempts, errors::text FROM outbox WHERE topic = $1 ORDER BY created_at, id",
        [@failover_topic]
      )

    rows
  end

  defp assert_failover_rows!(rows) do
    assert_equal!(
      Enum.map(rows, fn [status, _attempts, _errors] -> status end),
      List.duplicate("published", @failover_count),
      "все записи после failover опубликованы"
    )

    assert_equal!(
      Enum.uniq(Enum.map(rows, fn [_status, attempts, _errors] -> attempts end)),
      [0],
      "attempts записей не росли: record-отказов и requeue не было"
    )

    assert_equal!(
      Enum.uniq(Enum.map(rows, fn [_status, _attempts, errors] -> errors end)),
      ["[]"],
      "errors пусты: requeue_failed не вызывался"
    )
  end

  defp assert_processes_stopped!(pids, label) do
    for {name, pid} <- pids do
      if Process.whereis(name) != nil, do: raise("failover outbox: #{label}: имя #{inspect(name)} занято")
      if Process.alive?(pid), do: raise("failover outbox: #{label}: процесс #{inspect(name)} жив")
    end
  end

  # ===== база =====

  defp reset_database! do
    adapter = DAO.__adapter__()

    _ = adapter.storage_down(DAO.config())

    case adapter.storage_up(DAO.config()) do
      :ok -> :ok
      {:error, :already_up} -> :ok
      {:error, reason} -> raise("storage_up: #{inspect(reason)}")
    end
  end

  defp with_repo(fun) do
    {:ok, result, _apps} = Ecto.Migrator.with_repo(DAO, fun)
    result
  end

  defp table_names(repo) do
    %{rows: rows} =
      repo.query!(
        "SELECT table_name FROM information_schema.tables " <>
          "WHERE table_schema = 'public' AND table_type = 'BASE TABLE'"
      )

    MapSet.new(rows, &hd/1)
  end

  defp column?(name) do
    with_repo(fn repo ->
      %{rows: rows} =
        repo.query!(
          "SELECT column_name FROM information_schema.columns " <>
            "WHERE table_schema = 'public' AND table_name = 'inventory_items'"
        )

      Enum.any?(rows, fn [column] -> column == Atom.to_string(name) end)
    end)
  end

  defp applied_version(repo) do
    scalar!(repo, "SELECT coalesce(max(version), 0) FROM schema_migrations")
  end

  defp applied_version!, do: with_repo(&applied_version/1)

  defp scalar!(repo, sql) do
    %{rows: [[value]]} = repo.query!(sql)
    value
  end

  defp migration_versions do
    "priv/repo/migrations/*.exs"
    |> Path.wildcard()
    |> Enum.map(&migration_version/1)
    |> Enum.sort()
  end

  # Аддитивная миграция называется файлом, а не позицией: после неё добавлены миграции заказов,
  # и «последние две» больше не базовая с аддитивной.
  defp additive_versions do
    paths = Path.wildcard("priv/repo/migrations/*.exs")

    additive =
      Enum.find(paths, &String.contains?(&1, @additive_fragment)) ||
        raise("нет аддитивной миграции с #{inspect(@additive_fragment)}")

    additive_version = migration_version(additive)

    case paths |> Enum.map(&migration_version/1) |> Enum.filter(&(&1 < additive_version)) do
      [] -> raise("нет базовой миграции до аддитивной")
      baselines -> {Enum.max(baselines), additive_version}
    end
  end

  defp migration_version(path) do
    path |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()
  end

  defp outbox_statuses(topic) do
    %{rows: rows} = DAO.query!("SELECT status FROM outbox WHERE topic = $1 ORDER BY created_at", [topic])
    Enum.map(rows, &hd/1)
  end

  defp shipment_count do
    %{rows: [[count]]} = DAO.query!("SELECT count(*) FROM order_shipments")
    count
  end

  defp outbox_count do
    %{rows: [[count]]} = DAO.query!("SELECT count(*) FROM outbox")
    count
  end

  defp outbox_topic_count(%Core.Outbox.Topic{} = topic), do: outbox_topic_count(Core.Outbox.Topic.value(topic))

  defp outbox_topic_count(topic) when is_binary(topic) do
    %{rows: [[count]]} = DAO.query!("SELECT count(*) FROM outbox WHERE topic = $1", [topic])
    count
  end

  defp outbox_row(%Core.Outbox.Topic{} = topic), do: outbox_row(Core.Outbox.Topic.value(topic))

  defp outbox_row(topic) when is_binary(topic) do
    %{rows: [[status, attempts]]} =
      DAO.query!("SELECT status, attempts FROM outbox WHERE topic = $1 ORDER BY created_at DESC LIMIT 1", [topic])

    {status, attempts}
  end

  # Чистится только dedicated-база приёмки: namespace подписчика — единственный ключ, которым
  # check трогает DLQ; `core_test*` и чужие строки не затрагиваются.
  defp clear_dlq!(namespace) do
    database = DAO.config()[:database]

    if database != "project_reference_check",
      do: raise("mq_dlq чистится только в project_reference_check, текущая база: #{database}")

    %{num_rows: rows} =
      DAO.query!("DELETE FROM mq_dlq WHERE subscriber_name = $1", [Core.Prim.unwrap(namespace)])

    rows
  end

  defp dlq_rows(namespace) do
    %{rows: rows} =
      DAO.query!(
        "SELECT id, subscriber_name, status, reason, error, source_partition, source_offset, " <>
          "convert_from(body, 'UTF8'), attempts FROM mq_dlq WHERE subscriber_name = $1 ORDER BY id",
        [Core.Prim.unwrap(namespace)]
      )

    Enum.map(rows, fn [id, subscriber, status, reason, error, partition, offset, body, attempts] ->
      %{
        id: id,
        subscriber: subscriber,
        status: status,
        reason: reason,
        error: error,
        source_partition: partition,
        source_offset: offset,
        body: body,
        attempts: attempts
      }
    end)
  end

  defp dlq_statuses(namespace), do: Enum.map(dlq_rows(namespace), & &1.status)

  defp new_outbox_count(topic) do
    %{rows: [[count]]} =
      DAO.query!("SELECT count(*) FROM outbox WHERE topic = $1 AND status = 'new'", [topic])

    count
  end

  # ===== вывод =====

  defp phase(name, fun) do
    fun.()
    IO.puts("reference-check: #{name} — ok")
  end

  defp assert_equal!(left, right, label) do
    if left != right, do: raise("#{label}: ожидалось #{inspect(right)}, получено #{inspect(left)}")
    :ok
  end
end

ReferenceCheck.main()
