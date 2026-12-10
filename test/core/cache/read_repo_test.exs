defmodule Core.Cache.ReadRepoTest do
  # Кеш — именованный процесс и общий app env: тесты не параллелятся.
  use ExUnit.Case, async: false

  alias Core.Cache.Telemetry
  alias Core.CacheReadRepoFixture.Cached
  alias Core.CacheReadRepoFixture.Store
  alias Core.CacheReadRepoFixture.View
  alias Core.Context
  alias Core.Version

  require Core.Error

  @ttl_ms 5_000

  setup do
    previous = Application.get_env(:core, Cached)
    Application.put_env(:core, Cached, store: Store, ttl_ms: @ttl_ms)

    on_exit(fn ->
      Store.delete_handler()
      restore_env(Cached, previous)
    end)

    :ok
  end

  describe "чтение через кеш" do
    test "промах пишет значение, повтор — попадание" do
      start_cache!()
      attach()
      view = view()
      serve(fn :get, _args -> {:ok, view} end)
      id = make_ref()

      assert {:ok, ^view} = Cached.get(id, :current, Context.new())
      assert_received {:store_call, :get, [^id, :current, _context, []]}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :miss}}

      assert {:ok, ^view} = Cached.get(id, :current, Context.new())
      refute_receive {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :hit}}
    end

    test "not_found не кешируется" do
      start_cache!()
      attach()
      error = not_found()
      serve(fn :get, _args -> {:error, error} end)
      id = make_ref()

      assert {:error, ^error} = Cached.get(id, :current, Context.new())
      assert_received {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :store_error}}

      assert {:error, ^error} = Cached.get(id, :current, Context.new())
      assert_received {:store_call, :get, _args}
    end

    test "значение живёт с expire: ttl_ms" do
      start_cache!()
      serve(fn :get, _args -> {:ok, view()} end)
      id = make_ref()

      assert {:ok, _view} = Cached.get(id, :current, Context.new())
      assert {:ok, ttl} = Cachex.ttl(Cached.cache(), {Cached, id})
      assert ttl > 0 and ttl <= @ttl_ms
    end

    test "cache/0 и cache_name/0 — имя процесса и метка телеметрии" do
      assert Cached.cache() == Module.concat(Cached, Cache)
      assert Cached.cache_name() == inspect(Cached.cache())
    end
  end

  describe "обход кеша" do
    test "%Version{} идёт в store" do
      start_cache!()
      attach()
      version = Version.new!(1)
      id = make_ref()
      serve(fn :get, [^id, ^version, _context, []] -> {:ok, view()} end)

      assert {:ok, _view} = Cached.get(id, version, Context.new())
      assert {:ok, _view} = Cached.get(id, version, Context.new())

      assert_received {:store_call, :get, _args}
      assert_received {:store_call, :get, _args}
      refute_receive {:telemetry, _event, _measurements, _metadata}
      assert {:ok, 0} = Cachex.size(Cached.cache())
    end

    test "недопустимые opts идут в store без кеша" do
      start_cache!()
      attach()
      id = make_ref()
      serve(fn :get, _args -> {:ok, view()} end)

      assert {:ok, _view} = Cached.get(id, :current, Context.new(), prefix: "tenant")
      assert_received {:store_call, :get, [^id, :current, _context, [prefix: "tenant"]]}

      assert {:ok, _view} = Cached.get(id, :current, Context.new(), prefix: "tenant")
      assert_received {:store_call, :get, _args}
      refute_receive {:telemetry, _event, _measurements, _metadata}
    end

    test "прочие методы делегируются в store" do
      serve(fn :list, [context, []] -> [view(context)] end)
      context = Context.new()

      assert [%View{}] = Cached.list(context)
      assert_received {:store_call, :list, [^context, []]}
    end

    test "opts[:store] подменяет store и вырезается до делегирования" do
      Application.put_env(:core, Cached, store: Core.CacheReadRepoFixture.AltStore, ttl_ms: @ttl_ms)
      start_cache!()
      id = make_ref()
      view = view()
      serve(fn :get, [^id, :current, _context, [timeout: 50]] -> {:ok, view} end)

      assert {:ok, ^view} = Cached.get(id, :current, Context.new(), store: Store, timeout: 50)
      assert_received {:store_call, :get, _args}
    end
  end

  describe "get/3 и get!/4" do
    test "get/3 работает на сгенерированном фасаде" do
      start_cache!()
      view = view()
      serve(fn :get, _args -> {:ok, view} end)

      assert {:ok, ^view} = Cached.get(make_ref(), :current, Context.new())
    end

    test "get!/4 успеха возвращает значение store" do
      start_cache!()
      view = view()
      serve(fn :get, _args -> {:ok, view} end)

      assert Cached.get!(make_ref(), :current, Context.new()) == view
    end

    test "get!/4 отказа бросает то же, что store" do
      start_cache!()
      error = not_found()
      serve(fn :get, _args -> {:error, error} end)
      id = make_ref()

      from_store = assert_raise Core.Exc, fn -> Store.get!(id, :current, Context.new()) end
      from_facade = assert_raise Core.Exc, fn -> Cached.get!(id, :current, Context.new()) end

      assert Exception.message(from_facade) == Exception.message(from_store)
    end
  end

  describe "исходы и исключения store" do
    test "ошибка store не кешируется, вызывающий получает её же" do
      start_cache!()
      attach()
      error = not_found()
      serve(fn :get, _args -> {:error, error} end)

      assert {:error, ^error} = Cached.get(make_ref(), :current, Context.new())
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :store_error}}
    end

    test "исключение store долетает тем же исключением, store читается один раз" do
      start_cache!()
      attach()
      serve(fn :get, _args -> raise "boom" end)

      error = assert_raise RuntimeError, fn -> Cached.get(make_ref(), :current, Context.new()) end
      assert Exception.message(error) == "boom"
      assert_received {:store_call, :get, _args}
      refute_receive {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :store_error}}
    end

    test "throw store долетает тем же throw" do
      start_cache!()
      attach()
      serve(fn :get, _args -> throw(:boom) end)

      assert catch_throw(Cached.get(make_ref(), :current, Context.new())) == :boom
      assert_received {:store_call, :get, _args}
      refute_receive {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :store_error}}
    end

    test "exit store долетает тем же exit" do
      start_cache!()
      attach()
      serve(fn :get, _args -> exit(:boom) end)

      assert catch_exit(Cached.get(make_ref(), :current, Context.new())) == :boom
      assert_received {:store_call, :get, _args}
      refute_receive {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :store_error}}
    end

    test "недоступный кеш читает store и эмитит cache_error" do
      attach()
      view = view()
      serve(fn :get, _args -> {:ok, view} end)

      assert {:ok, ^view} = Cached.get(make_ref(), :current, Context.new())
      assert_received {:store_call, :get, _args}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :cache_error}}
    end
  end

  describe "окружение вызывающего в fallback" do
    test "OTel-контекст и Logger.metadata восстанавливаются внутри fallback" do
      :ok = Core.OtelFixture.attach()
      start_cache!()

      own = Logger.metadata()

      # Ключ — метка окружения вызывающего для проверки в fallback, форматтер логов его не выводит.
      # credo:disable-for-next-line Credo.Check.Warning.MissedMetadataKeyInLoggerConfig
      :ok = Logger.metadata(request_id: "r-1")
      on_exit(fn -> Logger.reset_metadata(own) end)

      test = self()
      view = view()

      Store.put_handler(fn :get, _args ->
        send(test, {:fallback, Core.Otel.inject(%{}), Keyword.get(Logger.metadata(), :request_id)})
        {:ok, view}
      end)

      Core.Otel.span("request", fn ->
        carrier = Core.Otel.inject(%{})

        assert {:ok, ^view} = Cached.get(make_ref(), :current, Context.new())
        assert_receive {:fallback, fallback_carrier, "r-1"}
        assert fallback_carrier == carrier
      end)
    end
  end

  # ---

  defp start_cache! do
    start_supervised!(%{id: Cached.cache(), start: {Cachex, :start_link, [Cached.cache()]}})
  end

  defp serve(responder) do
    test = self()

    Store.put_handler(fn op, args ->
      send(test, {:store_call, op, args})
      responder.(op, args)
    end)
  end

  defp attach do
    handler_id = "cache-read-repo-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler_id,
        Telemetry.request_event(),
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp view(context \\ Context.new()), do: %View{id: context, name: "view"}

  defp not_found do
    Core.Error.domain(__MODULE__, code: :not_found, ns: :fixture, message: "Не найдено")
  end

  defp restore_env(key, nil), do: Application.delete_env(:core, key)
  defp restore_env(key, value), do: Application.put_env(:core, key, value)
end
