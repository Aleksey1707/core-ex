# Runtime-приёмка reference-приложения профилей `app-crud`, `app-es` и `app-integration`.
#
# Запуск из каталога reference (так зовёт `make reference-check`):
#
#     MIX_ENV=check mix run --no-start --no-compile check.exs
#
# Живой брокер не нужен: optional-клиенты не собираются, доставка не поднимается, вход внешней
# системы читает fake-источник.
# База — только `project_reference_check`; `core_test*` не трогается.

defmodule ReferenceCheck do
  @moduledoc false

  alias Project.Infra.DAO

  @tables ~w(
    outbox es_events es_snapshots es_checkpoints es_key_reservations es_subject_keys
    mq_dlq mq_kafka_offsets mq_kafka_leases inventory_items order_shipments order_list
  )

  @additive_fragment "add_inventory_note"

  @spec main() :: :ok

  def main do
    # Миграции в одной VM загружаются повторно (чистая установка, baseline, откат):
    # переопределение их модулей — ожидаемо, шум в выводе не нужен.
    Code.compiler_options(ignore_module_conflict: true)

    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)

    phase("optional-клиенты отсутствуют", &check_optional_clients!/0)
    phase("чистая установка и таблицы библиотеки", &check_clean_install!/0)
    phase("ожидающая аддитивная миграция", &check_pending_migration!/0)
    phase("release-задачи migrate / rollback / requeue / republish", &check_release_tasks!/0)
    phase("старт OTP-приложения", &start_application!/0)
    phase("app-crud", &check_crud_scenario!/0)
    phase("app-es", &check_es_scenario!/0)
    phase("app-integration", &check_integration_scenario!/0)
    phase("остановка OTP-приложения", &stop_application!/0)

    IO.puts("reference-check: ok")
  end

  # ===== фазы =====

  defp check_optional_clients! do
    for module <- [Core.Mq.Stream.Connection, Core.Mq.Stream.Reader, Core.Mq.Kafka.Writer, Core.Mq.Kafka.Reader] do
      if Code.ensure_loaded?(module),
        do: raise("optional-клиент собран: #{inspect(module)}")
    end
  end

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

  defp start_application! do
    {:ok, _apps} = Application.ensure_all_started(:project_app)

    if Process.whereis(ProjectApp.Supervisor) == nil, do: raise("ProjectApp.Supervisor не запущен")

    children =
      ProjectApp.Supervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    for child <- [ProjectApp.PromEx, Project.Infra.DAO] do
      if child not in children, do: raise("нет ребёнка #{inspect(child)}: #{inspect(children)}")
    end

    if Enum.find_index(children, &(&1 == ProjectApp.PromEx)) >
         Enum.find_index(children, &(&1 == Project.Infra.DAO)),
       do: raise("PromEx должен стартовать раньше DAO: #{inspect(children)}")

    assert_equal!(Application.get_env(:project_app, Project.Authz), Project.Authz.Stub, "выбрана заглушка Authz")
    :ok = Project.Authz.validate!()

    assert_equal!(Core.Outbox.Supervisor.watch_list(ProjectApp.Application.outbox_opts()), [], "outbox выключен")

    assert_equal!(
      Core.Es.Projection.Supervisor.watch_list(ProjectApp.Application.projection_opts()),
      [],
      "проекции выключены"
    )

    if ProjectIngest.Source.Supervisor.children() == [], do: raise("источник внешней системы выключен")
    if ProjectIngest.Source.Supervisor not in children, do: raise("нет ребёнка источника внешней системы")

    watch =
      [%{component: "prom_ex", name: ProjectApp.PromEx}] ++ ProjectIngest.Source.Supervisor.watch_list()

    assert_equal!(ProjectApp.Application.watch_list(), watch, "watch_list overlay")

    for %{name: name} <- watch do
      if GenServer.whereis(name) == nil, do: raise("процесс #{inspect(name)} из watch_list не зарегистрирован")
    end

    assert_equal!(
      ProjectApp.PromEx.Mq.dlq_readers(),
      ProjectIngest.Source.Supervisor.dlq_readers(),
      "провайдер dlq_readers совпадает с деревом"
    )

    plugins = ProjectApp.PromEx.plugins()

    if not Enum.all?(plugins, &is_tuple/1), do: raise("ProjectApp.PromEx.plugins/0 не собрался")

    check_optional_clients!()
  end

  defp stop_application! do
    :ok = Application.stop(:project_app)

    if Process.whereis(ProjectApp.Supervisor) != nil, do: raise("ProjectApp.Supervisor жив после остановки приложения")

    for name <- [ProjectIngest.Source.Supervisor.reader_name(), ProjectIngest.Source.Subscriber] do
      if Process.whereis(name) != nil, do: raise("процесс источника жив после остановки: #{inspect(name)}")
    end
  end

  defp check_crud_scenario! do
    alias Project.Domain.Inventory.Item
    alias Project.Domain.Inventory.Item.Client.Usecases

    context = ProjectApp.ContextFactory.system()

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

    context = ProjectApp.ContextFactory.system()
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
        context_factory: &ProjectApp.ContextFactory.system/0
      )

    {:ok, %Shipment.View{order_id: order_id, item: "Виджет", status: "pending"}} =
      ShipmentUsecases.get_by_order(id, context)

    assert_equal!(order_id, Core.Prim.unwrap(id), "отгрузка заведена по заказу")
    assert_equal!(outbox_statuses(Order.Outbox.topic()), ["published"], "outbox: запись опубликована")

    :ok = Order.Projection.await(Order, id, 5_000)

    {:ok, %Order.View{version: 1, item: "Виджет", status: "placed"}} = OrderUsecases.get(id, context)

    :ok =
      Core.Outbox.Test.drain(Order.Reaction.Supervisor.subscribers(),
        context_factory: &ProjectApp.ContextFactory.system/0
      )

    assert_equal!(Core.Outbox.Test.dead_letters(self()), [], "мёртвых писем нет")
    assert_equal!(shipment_count(), 1, "повторный drain не завёл вторую отгрузку")

    elapsed = System.monotonic_time(:millisecond) - started

    IO.puts(
      "reference-check: app-es: order=#{Core.Prim.unwrap(id)} shipment=#{Core.Prim.unwrap(id)} " <>
        "elapsed_ms=#{elapsed}"
    )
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

    context = ProjectApp.ContextFactory.system()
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
        context_factory: &ProjectApp.ContextFactory.system/0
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
      :error,
      MqSubscriberReliable.run_once(Subscriber.opts()[:name]),
      "невалидная запись — повтор без DLQ, а не доменная ошибка агрегата"
    )

    assert_equal!(outbox_count(), outbox_before, "невалидная запись не оставила outbox")

    # Без DLQ (`dlq_writer` появится в 11) сообщение остаётся в источнике; check снимает его,
    # чтобы остановка приложения не зависела от повторов.
    :ok = SourceReader.commit(reader)

    IO.puts(
      "reference-check: app-integration: order=#{Core.Prim.unwrap(id)} " <>
        "source=#{Subscriber.topic()} reject=#{error.code}"
    )
  end

  defp ingest_message(id, item),
    do: ingest_message(Jason.encode!(%{"order_id" => Core.Prim.unwrap(id), "item" => item}))

  defp ingest_message(body) when is_binary(body) do
    topic = Core.Mq.Topic.new!(ProjectIngest.Source.Subscriber.topic())
    {:ok, message} = Core.Mq.Message.new(topic, %{}, body)
    message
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
