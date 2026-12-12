defmodule Core.Cache.InvalidatorAwaitTest do
  # Отметка дерева проекций — глобальное состояние ноды, кеш — именованный процесс, sandbox и
  # строка чекпоинта держатся до конца транзакции теста: тесты не параллелятся.
  use Core.DataCase,
    async: false

  import Core.EsAggregateRepoContract, only: [open: 0, rename: 1, write!: 3]

  alias Core.Cache.Telemetry
  alias Core.CacheInvalidatorAwaitFixture.Awaiting
  alias Core.CacheReadRepoFixture.Cached
  alias Core.CacheReadRepoFixture.Store
  alias Core.CacheReadRepoFixture.View
  alias Core.Context
  alias Core.Error
  alias Core.Es.Projection
  alias Core.EsFixture
  alias Core.EsFixture.Account
  alias Core.Mq
  alias Core.Outbox.Test

  @mark_key Projection.Supervisor.Mark
  @projection EsFixture.Projection
  @ttl_ms 5_000

  setup do
    previous = Application.get_env(:core, Cached)
    Application.put_env(:core, Cached, store: Store, ttl_ms: @ttl_ms)
    start_supervised!(%{id: Cached.cache(), start: {Cachex, :start_link, [Cached.cache()]}})

    on_exit(fn ->
      Store.delete_handler()
      :persistent_term.erase(@mark_key)
      restore_env(Cached, previous)
    end)

    :ok
  end

  describe "сборка" do
    test "await: у топика-модуля попадает в topics/0" do
      assert Awaiting.topics() == [{"accounts", [policy: :id, await: @projection]}]
    end

    test "await: у строкового топика — CompileError" do
      assert_raise CompileError, ~r/Cache\.Invalidator: topics: await: только у топика-модуля/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            topics: [
              {"accounts",
               policy: :id,
               id: :string,
               events: {#{inspect(Account.Event.Codec)}, :types},
               await: #{inspect(@projection)}}
            ]
        """)
      end
    end

    test "await: при policy: :all — CompileError" do
      assert_raise CompileError, ~r/Cache\.Invalidator: topics: await: только у топика с policy: :id/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            topics: [{#{inspect(Account.Outbox)}, policy: :all, await: #{inspect(@projection)}}]
        """)
      end
    end

    test "id: :aggregate с policy: :all — CompileError, а не инвалидация без ожидания" do
      assert_raise CompileError, ~r/Cache\.Invalidator: topics: id: только у топика с policy: :id/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            topics: [
              {#{inspect(Account.Outbox)}, policy: :all, id: :aggregate, await: #{inspect(@projection)}}
            ]
        """)
      end
    end

    test "await: при id: :string у топика-модуля — CompileError" do
      assert_raise CompileError, ~r/Cache\.Invalidator: topics: await: только у топика с policy: :id/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            topics: [
              {#{inspect(Account.Outbox)}, policy: :id, id: :string, await: #{inspect(@projection)}}
            ]
        """)
      end
    end

    test "агрегат топика не среди агрегатов await проекции — CompileError" do
      itinerary = inspect(EsFixture.Itinerary.Projection)

      assert_raise CompileError,
                   ~r/Cache\.Invalidator: topics: await: агрегат .* не среди агрегатов проекции #{Regex.escape(itinerary)}/,
                   fn ->
                     compile("""
                       use Core.Cache.Invalidator,
                         cache: #{inspect(Cached)},
                         topics: [
                           {#{inspect(Account.Outbox)}, policy: :id, await: #{itinerary}}
                         ]
                     """)
                   end
    end

    test "await: не модуль проекции — CompileError" do
      assert_raise CompileError, ~r/Cache\.Invalidator: topics: await: модуль .* должен экспортировать/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            topics: [{#{inspect(Account.Outbox)}, policy: :id, await: #{inspect(Store)}}]
        """)
      end
    end

    test "await_timeout_ms: не положительное целое — CompileError" do
      assert_raise CompileError, ~r/Cache\.Invalidator: await_timeout_ms: ожидается положительное целое/, fn ->
        compile("""
          use Core.Cache.Invalidator,
            cache: #{inspect(Cached)},
            await_timeout_ms: 0,
            topics: [{#{inspect(Account.Outbox)}, policy: :id}]
        """)
      end
    end
  end

  describe "ожидание проекции" do
    test "чекпоинт ниже события — {:error, %Error{}} с причиной :projection_timeout, инвалидации нет" do
      counter = serve_counter()
      id = at_checkpoint!()
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1

      write!(Account.Repo.Pg, id, [rename("Новое")])
      attach()

      assert {:error, %Error{kind: :app, ns: :cache} = error} =
               Awaiting.on_message(message(Account.ID.value(id)), nil, Context.new())

      assert %Error{kind: :app, ns: :es, code: :projection_timeout} = Error.root(error)

      refute_receive {:telemetry, _event, _measurements, _metadata}
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1
    end

    test "пересборка проекции — {:error, %Error{}} с причиной :projection_rebuilding" do
      id = at_checkpoint!()
      write!(Account.Repo.Pg, id, [rename("Новое")])

      Projection.Test.with_rebuilding([@projection], fn ->
        assert {:error, %Error{kind: :app, ns: :cache} = error} =
                 Awaiting.on_message(message(Account.ID.value(id)), nil, Context.new())

        assert %Error{kind: :app, ns: :es, code: :projection_rebuilding} = Error.root(error)
      end)
    end

    test "drain: до прогона проекции инвалидации нет, после run_until_idle — инвалидация и свежее значение" do
      counter = serve_counter()
      id = at_checkpoint!()
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1

      write!(Account.Repo.Pg, id, [rename("Новое")])
      attach()

      # Сообщение держится на повторе: ожидание не дождалось чекпоинта, но инвалидации нет.
      assert :ok = Test.drain(subscribers())
      refute_receive {:telemetry, _event, _measurements, _metadata}
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1
      assert Test.dead_letters(self()) == []

      assert :ok = Projection.Test.run_until_idle(@projection)
      assert :ok = Test.drain(subscribers())

      assert_receive {:telemetry, _event, %{count: 1}, %{cache: cache, result: :invalidated}}

      assert cache == Cached.cache_name()
      assert %View{name: "view-2"} = read(id)
      assert :atomics.get(counter, 1) == 2
      assert Test.dead_letters(self()) == []
    end
  end

  # ---

  defp compile(body) do
    module = Module.concat([__MODULE__, :"Compiled#{System.unique_integer([:positive])}"])

    Code.compile_string("""
    defmodule #{inspect(module)} do
      @moduledoc false

      #{body}
    end
    """)
  end

  # Проекция прогнана по открытию счёта: чекпоинт стоит на событии, следующее — ниже цели.
  defp at_checkpoint! do
    :ignore = Projection.Supervisor.start_link(projections: [@projection], enabled: false)

    id = Account.ID.new()
    write!(Account.Repo.Pg, id, [open()])
    assert :ok = Projection.Test.run_until_idle(@projection)
    id
  end

  defp message(aggregate_id) do
    {:ok, message} =
      Mq.Message.new(
        Mq.Topic.new!("accounts"),
        %{"name" => "account.renamed", "aggr_id" => aggregate_id},
        "{}"
      )

    message
  end

  defp subscribers do
    Enum.map(Awaiting.topics(), fn {topic, _opts} ->
      [
        name: :cache_invalidator_await,
        topic: topic,
        from_message: &Awaiting.from_message/1,
        on_message: &Awaiting.on_message/3
      ]
    end)
  end

  defp read(id) do
    {:ok, view} = Cached.get(id, :current, Context.new())
    view
  end

  defp serve_counter do
    counter = :atomics.new(1, [])

    Store.put_handler(fn :get, [_id, :current, context, _opts] ->
      n = :atomics.add_get(counter, 1, 1)
      {:ok, %View{id: context, name: "view-#{n}"}}
    end)

    counter
  end

  defp attach do
    handler_id = "cache-invalidator-await-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler_id,
        Telemetry.invalidation_event(),
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp restore_env(key, nil), do: Application.delete_env(:core, key)
  defp restore_env(key, value), do: Application.put_env(:core, key, value)
end
