# Runtime-приёмка reference-приложения профиля `app-crud`.
#
# Запуск из каталога reference (так зовёт `make reference-check`):
#
#     MIX_ENV=check mix run --no-start --no-compile check.exs
#
# Живой брокер не нужен: optional-клиенты не собираются, доставка не поднимается.
# База — только `project_reference_check`; `core_test*` не трогается.

defmodule ReferenceCheck do
  @moduledoc false

  alias Project.Infra.DAO

  @tables ~w(
    outbox es_events es_snapshots es_checkpoints es_key_reservations es_subject_keys
    mq_dlq mq_kafka_offsets mq_kafka_leases inventory_items
  )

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
    phase("старт и остановка OTP-приложения", &check_application!/0)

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
    assert_equal!(applied_version!(), additive, "в БД максимальная аддитивная версия")

    :ok = ProjectApp.Release.rollback(additive)

    assert_equal!(column?(:note), false, "Release.rollback откатил аддитивную миграцию")
    assert_equal!(applied_version!(), baseline, "после rollback осталась базовая версия")

    :ok = ProjectApp.Release.migrate()

    assert_equal!(column?(:note), true, "повторный Release.migrate вернул аддитивную миграцию")
  end

  defp check_release_tasks! do
    :ok = ProjectApp.Release.outbox_requeue(:all)
    :ok = ProjectApp.Release.outbox_republish_since(DateTime.utc_now())
    :ok = ProjectApp.Release.dlq_requeue(:all)
  end

  defp check_application! do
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

    watch = ProjectApp.Application.watch_list()

    assert_equal!(watch, [%{component: "prom_ex", name: ProjectApp.PromEx}], "watch_list выключенного overlay")

    for %{name: name} <- watch do
      if GenServer.whereis(name) == nil, do: raise("процесс #{inspect(name)} из watch_list не зарегистрирован")
    end

    plugins = ProjectApp.PromEx.plugins()

    if not Enum.all?(plugins, &is_tuple/1), do: raise("ProjectApp.PromEx.plugins/0 не собрался")

    check_crud_scenario!()
    check_optional_clients!()

    :ok = Application.stop(:project_app)

    if Process.whereis(ProjectApp.Supervisor) != nil, do: raise("ProjectApp.Supervisor жив после остановки приложения")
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
    |> Enum.map(fn path ->
      path |> Path.basename() |> String.split("_", parts: 2) |> hd() |> String.to_integer()
    end)
    |> Enum.sort()
  end

  defp additive_versions do
    versions = migration_versions()

    case versions do
      _ when length(versions) < 2 -> raise("нужны базовая и аддитивная миграции")
      _ -> {Enum.at(versions, -2), List.last(versions)}
    end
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
