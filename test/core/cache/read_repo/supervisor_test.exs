defmodule Core.Cache.ReadRepo.SupervisorTest do
  # Кеш — именованный процесс и общий app env: тесты не параллелятся.
  use ExUnit.Case,
    async: false

  import ExUnit.CaptureLog

  alias Core.Cache.ReadRepo
  alias Core.CacheInvalidatorAwaitFixture.Awaiting
  alias Core.CacheInvalidatorFixture.ByID
  alias Core.CacheInvalidatorFixture.TwoTopics
  alias Core.CacheReadRepoFixture.Cached
  alias Core.CacheReadRepoFixture.Store
  alias Core.CacheReadRepoFixture.View
  alias Core.Context
  alias Core.Mq

  @tree __MODULE__.Tree
  @connection __MODULE__.Connection
  @subscriber_name "order-cache"
  @ttl_ms 5_000

  defmodule Connection do
    @moduledoc false

    def connect, do: :ok
    def create_stream(_topic), do: :ok
    def subscribe(_stream, _pid, _offset, _credit), do: {:ok, 1}
    def query_offset(_topic, _subscriber), do: {:error, :not_found}
    def store_offset(_topic, _subscriber, _offset), do: :ok
    def unsubscribe(_id), do: :ok
    def credit(_id, _credit), do: :ok
  end

  defmodule EmptyTopics do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: []
  end

  defmodule ForeignCache do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.CachedScoped,
      topics: [{Core.EsFixture.Account.Outbox, policy: :id}]
  end

  setup do
    previous = Application.get_env(:core, Cached)
    Application.put_env(:core, Cached, store: Store, ttl_ms: @ttl_ms)

    on_exit(fn ->
      Store.delete_handler()
      restore_env(Cached, previous)
    end)

    :ok
  end

  describe "старт" do
    test "Cachex фасада, затем дерево подписчиков; info «запущен»" do
      opts = tree_opts()
      log = capture_info(fn -> start_tree!(opts) end)

      assert log =~ "дерево кеша: запущен"
      assert Process.whereis(Cached.cache()) != nil
      assert Process.whereis(reader_name(opts, "accounts")) != nil
      assert Process.whereis(subscriber_name(opts, "accounts")) != nil
    end

    test "фасад читает через поднятый Cachex" do
      serve(fn :get, _args -> {:ok, %View{name: "view"}} end)
      start_tree!(tree_opts())
      id = make_ref()

      assert {:ok, %View{name: "view"}} = Cached.get(id, :current, Context.new())
      assert_received {:store_call, :get, [^id, :current, _context, []]}
    end

    test "выключенный корень — :ignore, info «отключён», процессов нет" do
      opts = Keyword.put(tree_opts(), :enabled, false)

      log =
        capture_info(fn ->
          assert :ignore = ReadRepo.Supervisor.start_link(opts)
        end)

      assert log =~ "дерево кеша: отключено"
      assert Process.whereis(Cached.cache()) == nil
    end

    test "выключенный инвалидатор оставляет Cachex и фасад попадает в кеш" do
      serve(fn :get, _args -> {:ok, %View{name: "view"}} end)
      opts = tree_opts(invalidator: [enabled: false, instance: nil])
      log = capture_info(fn -> start_tree!(opts) end)

      assert log =~ "дерево кеша: инвалидатор отключён"
      assert Process.whereis(Cached.cache()) != nil
      assert Process.whereis(subscriber_name(opts, "accounts")) == nil

      assert {:ok, %View{name: "view"}} = Cached.get(make_ref(), :current, Context.new())
    end

    test "топик инвалидатора с await: поднимается: дерево читает только топик" do
      opts = tree_opts(invalidator: [module: Awaiting])
      start_tree!(opts)

      assert Process.whereis(reader_name(opts, "accounts")) != nil
    end

    test "child_spec: id — name: дерева, по умолчанию модуль фасада" do
      assert %{id: @tree, type: :supervisor} = ReadRepo.Supervisor.child_spec(tree_opts())
      assert %{id: Cached, type: :supervisor} = ReadRepo.Supervisor.child_spec(Keyword.delete(tree_opts(), :name))
    end
  end

  describe "курсор" do
    test "instance: — хвост `<subscriber_name>.<instance>`" do
      opts = tree_opts(invalidator: [instance: "pod-1"])
      start_tree!(opts)

      assert cursor(opts, "accounts") == "#{@subscriber_name}.pod-1"
    end

    test "символы вне ^[a-zA-Z0-9._-]+$ заменяются на _" do
      opts = tree_opts(invalidator: [instance: :"pod@1/blue"])
      start_tree!(opts)

      assert cursor(opts, "accounts") == "#{@subscriber_name}.pod_1_blue"
    end

    test "instance: по умолчанию — node() при распределённом Erlang, иначе обязательна" do
      opts =
        Keyword.update!(tree_opts(), :invalidator, &Keyword.delete(&1, :instance))

      if Node.alive?() do
        start_tree!(opts)
        assert cursor(opts, "accounts") == "#{@subscriber_name}.#{sanitize(node())}"
      else
        assert_raise ArgumentError, ~r/instance/, fn -> ReadRepo.Supervisor.start_link(opts) end
      end
    end

    test "курсор длиннее Core.Mq.SubscriberName — ArgumentError" do
      opts = tree_opts(invalidator: [instance: String.duplicate("i", 200)])

      assert_raise ArgumentError, ~r/SubscriberName/, fn -> ReadRepo.Supervisor.start_link(opts) end
    end
  end

  describe "опции" do
    test "проверяются при любом enabled:" do
      for enabled <- [true, false] do
        opts = Keyword.put(tree_opts(), :enabled, enabled)

        assert_raise ArgumentError, ~r/required :cache option not found/, fn ->
          ReadRepo.Supervisor.start_link(Keyword.delete(opts, :cache))
        end

        assert_raise ArgumentError, ~r/unknown options \[:other\]/, fn ->
          ReadRepo.Supervisor.start_link(Keyword.put(opts, :other, true))
        end

        assert_raise ArgumentError, ~r/invalid value for :cache option: ожидается модуль/, fn ->
          ReadRepo.Supervisor.start_link(Keyword.put(opts, :cache, "cache"))
        end
      end
    end

    test "name: — атом, из него строятся имена процессов" do
      opts = Keyword.put(tree_opts(), :name, "not-an-atom")

      assert_raise ArgumentError, ~r/invalid value for :name option/, fn ->
        ReadRepo.Supervisor.start_link(opts)
      end
    end

    test "invalidator: — обязательные поля и неизвестные ключи" do
      for {opts, expected} <- [
            {Keyword.delete(tree_opts(), :invalidator), ~r/required :invalidator option not found/},
            {tree_opts(invalidator: [module: nil]), ~r/invalid value for :module option/},
            {tree_opts(invalidator: [enabled: :yes]), ~r/invalid value for :enabled option/},
            {tree_opts(invalidator: [subscriber_name: ""]), ~r/subscriber_name/},
            {tree_opts(invalidator: [unknown: 1]), ~r/unknown options \[:unknown\]/}
          ] do
        assert_raise ArgumentError, expected, fn -> ReadRepo.Supervisor.start_link(opts) end
      end
    end

    test "reader: без полей дерева" do
      for key <- ~w(name topic subscriber_name initial_offset)a do
        opts = tree_opts(invalidator: [reader: [{key, :x}]])

        assert_raise ArgumentError, ~r/reader.*без :#{key}/, fn ->
          ReadRepo.Supervisor.start_link(opts)
        end
      end
    end

    test "subscriber: без полей дерева и DLQ" do
      for key <-
            ~w(name topic reader_module reader subscribe from_message on_message dlq_writer dlq_handle dlq_topic max_attempts)a do
        opts = tree_opts(invalidator: [subscriber: [{key, :x}]])

        assert_raise ArgumentError, ~r/subscriber.*без :#{key}/, fn ->
          ReadRepo.Supervisor.start_link(opts)
        end
      end
    end

    test "при enabled: true — ttl_ms фасада задан и положителен" do
      Application.put_env(:core, Cached, store: Store)

      assert_raise ArgumentError, ~r/ttl_ms/, fn -> ReadRepo.Supervisor.start_link(tree_opts()) end

      Application.put_env(:core, Cached, store: Store, ttl_ms: 0)

      assert_raise ArgumentError, ~r/ttl_ms/, fn -> ReadRepo.Supervisor.start_link(tree_opts()) end
    end

    test "при enabled: true — store реализует behaviour фасада" do
      Application.put_env(:core, Cached, store: Core.CacheReadRepoFixture.AltStore, ttl_ms: @ttl_ms)

      assert_raise ArgumentError, ~r/AltStore.*get!/, fn -> ReadRepo.Supervisor.start_link(tree_opts()) end
    end

    test "при enabled: true — cache() инвалидатора совпадает с фасадом" do
      opts = tree_opts(invalidator: [module: ForeignCache])

      assert_raise ArgumentError, ~r/cache\(\) инвалидатора/, fn ->
        ReadRepo.Supervisor.start_link(opts)
      end
    end

    test "при enabled: true — топики инвалидатора не пусты" do
      opts = tree_opts(invalidator: [module: EmptyTopics])

      assert_raise ArgumentError, ~r/топик/, fn -> ReadRepo.Supervisor.start_link(opts) end
    end

    test "при enabled: false — модуль и топики инвалидатора не читаются" do
      opts =
        tree_opts(invalidator: [module: __MODULE__.MissingInvalidator, enabled: false, instance: nil])
        |> Keyword.put(:enabled, false)

      assert :ignore = ReadRepo.Supervisor.start_link(opts)
    end
  end

  describe "watch_list/1" do
    test "корень включён, инвалидатор включён: Cachex и элементы дерева подписчиков" do
      opts = tree_opts()
      start_tree!(opts)

      assert ReadRepo.Supervisor.watch_list(opts) == [
               %{component: "cache:#{inspect(Cached)}", name: Cached.cache()},
               %{
                 component: "mq_reader:#{inspect(Cached)}:accounts",
                 name: reader_name(opts, "accounts")
               },
               %{
                 component: "mq_subscriber:#{inspect(Cached)}:accounts",
                 name: subscriber_name(opts, "accounts")
               }
             ]
    end

    test "инвалидатор выключен: остаётся Cachex" do
      opts = tree_opts(invalidator: [enabled: false])

      assert ReadRepo.Supervisor.watch_list(opts) == [
               %{component: "cache:#{inspect(Cached)}", name: Cached.cache()}
             ]
    end

    test "корень выключен: пусто при обоих тумблерах инвалидатора" do
      for enabled <- [true, false] do
        opts = tree_opts(invalidator: [enabled: enabled]) |> Keyword.put(:enabled, false)
        assert ReadRepo.Supervisor.watch_list(opts) == []
      end
    end
  end

  describe "stream_readers/1" do
    test "читатели всех топиков под меткой mq_reader" do
      opts = tree_opts(invalidator: [module: TwoTopics])

      assert ReadRepo.Supervisor.stream_readers(opts) == [
               reader_item(opts, "accounts"),
               reader_item(opts, "itineraries")
             ]
    end

    test "инвалидатор или корень выключен: пусто" do
      assert ReadRepo.Supervisor.stream_readers(tree_opts(invalidator: [enabled: false])) == []
      assert ReadRepo.Supervisor.stream_readers(tree_opts() |> Keyword.put(:enabled, false)) == []
    end
  end

  # ---

  defp tree_opts(overrides \\ []) do
    invalidator = [
      module: ByID,
      enabled: true,
      subscriber_name: @subscriber_name,
      instance: "pod-1",
      reader: [connection: @connection, retry_min_ms: 10],
      subscriber: [poll_interval_ms: 60_000]
    ]

    [
      enabled: true,
      cache: Cached,
      name: @tree,
      invalidator: Keyword.merge(invalidator, Keyword.get(overrides, :invalidator, []))
    ] ++ Keyword.drop(overrides, [:invalidator])
  end

  defp start_tree!(opts) do
    {:ok, pid} = start_supervised({ReadRepo.Supervisor, opts})
    pid
  end

  defp reader_item(opts, topic) do
    %{
      component: "mq_reader:#{inspect(Cached)}:#{topic}",
      name: reader_name(opts, topic)
    }
  end

  defp reader_name(opts, topic) do
    opts
    |> ReadRepo.Supervisor.stream_readers()
    |> Enum.find(&String.ends_with?(&1.component, ":#{topic}"))
    |> Map.fetch!(:name)
  end

  defp subscriber_name(opts, topic) do
    root = Keyword.get(opts, :name) || Keyword.fetch!(opts, :cache)
    Module.concat([root, Subscriber, topic])
  end

  defp cursor(opts, topic) do
    opts
    |> reader_name(topic)
    |> :sys.get_state()
    |> Map.fetch!(:subscriber_name)
    |> Mq.SubscriberName.value()
  end

  defp sanitize(value), do: String.replace(Atom.to_string(value), ~r/[^a-zA-Z0-9._-]/, "_")

  defp serve(responder) do
    test = self()

    Store.put_handler(fn op, args ->
      send(test, {:store_call, op, args})
      responder.(op, args)
    end)
  end

  defp capture_info(fun) do
    Logger.put_module_level(ReadRepo.Supervisor, :info)

    try do
      capture_log(fun)
    after
      Logger.delete_module_level(ReadRepo.Supervisor)
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:core, key)
  defp restore_env(key, value), do: Application.put_env(:core, key, value)
end
