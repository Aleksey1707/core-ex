defmodule Core.Cache.InvalidatorTest do
  # Кеш — именованный процесс, общий app env и sandbox: тесты не параллелятся.
  use Core.DataCase,
    async: false

  import Core.EsAggregateRepoContract, only: [open: 0, rename: 1, write!: 3]
  import ExUnit.CaptureLog

  alias Core.Cache.Telemetry
  alias Core.CacheInvalidatorFixture
  alias Core.CacheReadRepoFixture.Cached
  alias Core.CacheReadRepoFixture.Store
  alias Core.CacheReadRepoFixture.View
  alias Core.Context
  alias Core.EsFixture.Account
  alias Core.Mq
  alias Core.Outbox
  alias Core.Outbox.Test

  require Core.Error

  @ttl_ms 5_000

  setup context do
    previous = Application.get_env(:core, Cached)
    Application.put_env(:core, Cached, store: Store, ttl_ms: @ttl_ms)

    if !context[:no_cache],
      do: start_supervised!(%{id: Cached.cache(), start: {Cachex, :start_link, [Cached.cache()]}})

    on_exit(fn ->
      Store.delete_handler()
      CacheInvalidatorFixture.FailingCache.delete_handler()
      restore_env(Cached, previous)
    end)

    :ok
  end

  describe "событие из топика" do
    test "гасит id: после drain фасад читает свежее значение" do
      counter = serve_counter()
      id = Account.ID.new()
      write!(Account.Repo.Pg, id, [open()])

      assert %View{name: "view-1"} = read(id)
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1

      write!(Account.Repo.Pg, id, [rename("Новое")])
      attach()

      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.ByID))

      assert %View{name: "view-2"} = read(id)
      assert :atomics.get(counter, 1) == 2
      assert Test.dead_letters(self()) == []

      assert_receive {:telemetry, _event, %{count: 1}, %{cache: cache, result: :invalidated}}

      assert cache == Cached.cache_name()
    end

    test "чужой тег пропускается молча: без метрики и лога" do
      attach()
      id = Account.ID.new()
      append_raw!("accounts", "account.unknown", Account.ID.value(id), %{"payload" => true})

      log = capture_log(fn -> :ok = Test.drain(subscribers(CacheInvalidatorFixture.ByID)) end)

      assert log == ""
      refute_receive {:telemetry, _event, _measurements, _metadata}
      assert Test.dead_letters(self()) == []
    end

    test "подмножество событий: тег вне {Кодек, :функция} пропускается" do
      counter = serve_counter()
      id = Account.ID.new()
      assert %View{name: "view-1"} = read(id)

      append_raw!("accounts", "account.opened.v1", Account.ID.value(id), %{})
      :ok = Test.drain(subscribers(CacheInvalidatorFixture.Subset))

      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1

      append_raw!("accounts", "account.renamed", Account.ID.value(id), %{})
      :ok = Test.drain(subscribers(CacheInvalidatorFixture.Subset))

      assert %View{name: "view-2"} = read(id)
      assert :atomics.get(counter, 1) == 2
    end

    test "старый тег из upcasts: входит в набор по умолчанию и гасит id" do
      counter = serve_counter()
      id = Account.ID.new()
      assert %View{name: "view-1"} = read(id)

      # Нагрузка старого конверта не разбирается: читаются только заголовки.
      append_raw!("accounts", "account.opened.v1", Account.ID.value(id), %{})

      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.ByID))
      assert %View{name: "view-2"} = read(id)
      assert :atomics.get(counter, 1) == 2
    end

    test "политика :all гасит весь кеш" do
      counter = serve_counter()
      [first, second] = [Account.ID.new(), Account.ID.new()]
      assert %View{name: "view-1"} = read(first)
      assert %View{name: "view-2"} = read(second)

      append_raw!("accounts", "account.renamed", Account.ID.value(first), %{})

      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.All))
      assert %View{name: "view-3"} = read(first)
      assert %View{name: "view-4"} = read(second)
      assert :atomics.get(counter, 1) == 4
    end
  end

  describe "битый aggr_id" do
    test "по умолчанию — warning, :broken_id и полный сброс" do
      counter = serve_counter()
      id = Account.ID.new()
      assert %View{name: "view-1"} = read(id)
      attach()

      append_raw!("accounts", "account.renamed", "not-an-id", %{})

      log = capture_log(fn -> :ok = Test.drain(subscribers(CacheInvalidatorFixture.ByID)) end)

      assert log =~ "broken_id"
      assert %View{name: "view-2"} = read(id)
      assert :atomics.get(counter, 1) == 2

      assert_receive {:telemetry, _event, %{count: 1}, %{cache: cache, result: :broken_id}}

      assert cache == Cached.cache_name()
    end

    test "on_invalid_id: :skip — warning, :broken_id и {:skip, :invalid_aggregate_id}" do
      counter = serve_counter()
      id = Account.ID.new()
      assert %View{name: "view-1"} = read(id)
      attach()

      append_raw!("accounts", "account.renamed", "not-an-id", %{})

      log = capture_log(fn -> :ok = Test.drain(subscribers(CacheInvalidatorFixture.Skipping)) end)

      assert log =~ "broken_id"
      assert %View{name: "view-1"} = read(id)
      assert :atomics.get(counter, 1) == 1

      assert_receive {:telemetry, _event, %{count: 1}, %{cache: cache, result: :broken_id}}

      assert cache == Cached.cache_name()
      assert Test.dead_letters(self()) == []
    end
  end

  describe "два топика" do
    test ":id гасит свой id, :all — весь кеш" do
      counter = serve_counter()
      [account_id, other] = [Account.ID.new(), Account.ID.new()]
      write!(Account.Repo.Pg, account_id, [open()])

      assert %View{name: "view-1"} = read(account_id)
      assert %View{name: "view-2"} = read(other)

      write!(Account.Repo.Pg, account_id, [rename("Новое")])
      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.TwoTopics))

      assert %View{name: "view-3"} = read(account_id)
      assert %View{name: "view-2"} = read(other)

      append_raw!("itineraries", "itinerary.planned", "route-1", %{})
      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.TwoTopics))

      assert %View{name: "view-4"} = read(other)
      assert %View{name: "view-5"} = read(account_id)
      assert :atomics.get(counter, 1) == 5
    end
  end

  describe "строковый топик" do
    test "id: :string — ключ инвалидации равен заголовку aggr_id" do
      counter = serve_counter()
      assert %View{name: "view-1"} = read("acc-1")

      append_raw!("accounts", "account.renamed", "acc-1", %{})
      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.StringTopic))

      assert %View{name: "view-2"} = read("acc-1")
      assert :atomics.get(counter, 1) == 2
    end

    test "id: {Модуль, :функция} — id разбирает объявленная функция" do
      counter = serve_counter()
      assert %View{name: "view-1"} = read({:custom, "acc-1"})

      append_raw!("accounts", "account.renamed", "acc-1", %{})
      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.StringByFunction))

      assert %View{name: "view-2"} = read({:custom, "acc-1"})
      assert :atomics.get(counter, 1) == 2
    end
  end

  describe "отказ кеша" do
    test "invalidate/1 отказал — полный сброс, исход :cleared" do
      id = Account.ID.new()
      write!(Account.Repo.Pg, id, [open()])
      test = self()

      CacheInvalidatorFixture.FailingCache.put_handler(fn call ->
        send(test, {:cache_call, call})

        case call do
          {:invalidate, _id} -> {:error, failure()}
          :invalidate_all -> :ok
        end
      end)

      attach()

      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.Failing))

      assert_received {:cache_call, {:invalidate, ^id}}
      assert_received {:cache_call, :invalidate_all}
      assert Test.dead_letters(self()) == []

      assert_receive {:telemetry, _event, %{count: 1}, %{cache: cache, result: :cleared}}

      assert cache == CacheInvalidatorFixture.FailingCache.cache_name()
    end

    test "отказали и invalidate/1, и invalidate_all/0 — {:error, %Error{}}" do
      CacheInvalidatorFixture.FailingCache.put_handler(fn
        {:invalidate, _id} -> {:error, failure()}
        :invalidate_all -> {:error, failure()}
      end)

      append_raw!("accounts", "account.renamed", Account.ID.value(Account.ID.new()), %{})

      subscriber =
        CacheInvalidatorFixture.Failing
        |> subscribers()
        |> hd()
        |> Keyword.put(:max_attempts, 1)

      capture_log(fn -> :ok = Test.drain([subscriber]) end)

      assert [%Test.DeadLetter{error: %Core.Error{ns: :cache}}] = Test.dead_letters(self())
    end

    @tag :no_cache
    test "незапущенный кеш — :ok" do
      id = Account.ID.new()
      write!(Account.Repo.Pg, id, [open()])

      assert :ok = Test.drain(subscribers(CacheInvalidatorFixture.ByID))
      assert Test.dead_letters(self()) == []
    end
  end

  describe "сгенерированные функции" do
    test "cache/0, topics/0 и from_message/1; тело не читается" do
      assert CacheInvalidatorFixture.ByID.cache() == Cached
      assert CacheInvalidatorFixture.ByID.topics() == [{"accounts", [policy: :id]}]

      message = message("accounts", "account.renamed", "acc-1", "not-a-json")
      assert {:ok, ^message} = CacheInvalidatorFixture.ByID.from_message(message)
    end

    test "все сгенерированные функции переопределяемы" do
      assert CacheInvalidatorFixture.Overridden.topics() == [{"override", [policy: :all]}]

      message = message("accounts", "account.renamed", "acc-1")
      assert {:skip, :overridden} = CacheInvalidatorFixture.Overridden.on_message(message, nil, Context.new())
    end
  end

  # ---

  defp subscribers(module) do
    Enum.map(module.topics(), fn {topic, _opts} ->
      [
        name: :"cache_invalidator_#{topic}",
        topic: topic,
        from_message: &module.from_message/1,
        on_message: &module.on_message/3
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

  defp append_raw!(topic, name, aggregate_id, payload) do
    headers = %{"name" => name, "aggr_id" => aggregate_id}

    {:ok, record} =
      Outbox.Record.new(
        Outbox.Topic.new!(topic),
        Outbox.Key.new!(aggregate_id),
        Outbox.Name.new!(name),
        payload,
        headers
      )

    :ok = Outbox.Repo.Pg.append([record], Context.new())
  end

  defp message(topic, name, aggregate_id, body \\ "{}") do
    {:ok, message} =
      Mq.Message.new(Mq.Topic.new!(topic), %{"name" => name, "aggr_id" => aggregate_id}, body)

    message
  end

  defp attach do
    handler_id = "cache-invalidator-#{inspect(self())}"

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

  defp failure do
    Core.Error.app(__MODULE__, code: :cache_failed, ns: :cache, message: "Кеш отказал")
  end

  defp restore_env(key, nil), do: Application.delete_env(:core, key)
  defp restore_env(key, value), do: Application.put_env(:core, key, value)
end
