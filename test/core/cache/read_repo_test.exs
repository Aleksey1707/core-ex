defmodule Core.Cache.ReadRepoTest do
  # Кеш — именованный процесс и общий app env: тесты не параллелятся.
  use ExUnit.Case,
    async: false

  alias Core.Cache.Telemetry
  alias Core.CacheReadRepoFixture.Cached
  alias Core.CacheReadRepoFixture.CachedScoped
  alias Core.CacheReadRepoFixture.Store
  alias Core.CacheReadRepoFixture.View
  alias Core.Context
  alias Core.Version

  require Core.Error

  @ttl_ms 5_000

  setup do
    previous = {env(Cached), env(CachedScoped)}
    Application.put_env(:core, Cached, store: Store, ttl_ms: @ttl_ms)
    Application.put_env(:core, CachedScoped, store: Store, ttl_ms: @ttl_ms)

    on_exit(fn ->
      Store.delete_handler()
      restore_env(Cached, elem(previous, 0))
      restore_env(CachedScoped, elem(previous, 1))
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

  describe "поколения" do
    test "значение несёт токены epoch и gen, маркеры живут 2 × ttl" do
      start_cache!()
      view = view()
      serve(fn :get, _args -> {:ok, view} end)
      id = make_ref()

      assert {:ok, ^view} = Cached.get(id, :current, Context.new())

      assert {:ok, {epoch, gen, {:ok, ^view}}} = Cachex.get(Cached.cache(), {Cached, id})
      assert is_reference(epoch)
      assert is_reference(gen)

      assert {:ok, ^epoch} = Cachex.get(Cached.cache(), {:epoch, Cached})
      assert {:ok, ^gen} = Cachex.get(Cached.cache(), {:gen, Cached, id})

      for marker <- [{:epoch, Cached}, {:gen, Cached, id}] do
        assert {:ok, ttl} = Cachex.ttl(Cached.cache(), marker)
        assert ttl > @ttl_ms and ttl <= 2 * @ttl_ms
      end
    end

    test "маркер переживает повторную запись значения после истечения TTL" do
      ttl_ms = 300
      Application.put_env(:core, Cached, store: Store, ttl_ms: ttl_ms)
      start_cache!()
      count = counter()
      view = view()
      id = make_ref()

      blocking_handler(count, [{:reply, view}, {:reply, view}])

      assert {:ok, ^view} = Cached.get(id, :current, Context.new())
      assert {:ok, {epoch, gen, _value}} = Cachex.get(Cached.cache(), {Cached, id})

      Process.sleep(ttl_ms + 50)

      assert {:ok, nil} = Cachex.get(Cached.cache(), {Cached, id})
      assert {:ok, ^epoch} = Cachex.get(Cached.cache(), {:epoch, Cached})
      assert {:ok, ^gen} = Cachex.get(Cached.cache(), {:gen, Cached, id})

      assert {:ok, ^view} = Cached.get(id, :current, Context.new())
      assert {:ok, {^epoch, ^gen, {:ok, ^view}}} = Cachex.get(Cached.cache(), {Cached, id})
      assert :atomics.get(count, 1) == 2
    end
  end

  describe "инвалидация" do
    test "незапущенный кеш — :ok" do
      assert :ok = Cached.invalidate(make_ref())
      assert :ok = Cached.invalidate_all()
    end

    test "invalidate/1 гасит id, invalidate_all/0 — весь кеш" do
      start_cache!()
      count = counter()
      id = make_ref()
      other = make_ref()

      Store.put_handler(fn :get, [_id, :current, context, _opts] ->
        n = :atomics.add_get(count, 1, 1)
        {:ok, %View{id: context, name: "view-#{n}"}}
      end)

      assert {:ok, %View{name: "view-1"}} = Cached.get(id, :current, Context.new())
      assert {:ok, %View{name: "view-2"}} = Cached.get(other, :current, Context.new())

      assert :ok = Cached.invalidate(id)
      assert {:ok, %View{name: "view-3"}} = Cached.get(id, :current, Context.new())
      assert {:ok, %View{name: "view-2"}} = Cached.get(other, :current, Context.new())

      assert :ok = Cached.invalidate_all()
      assert {:ok, %View{name: "view-4"}} = Cached.get(id, :current, Context.new())
      assert {:ok, %View{name: "view-5"}} = Cached.get(other, :current, Context.new())
    end
  end

  describe "гонки инвалидации" do
    test "чтение, начатое до invalidate/1, не оставляет устаревшее значение" do
      start_cache!()
      attach()
      count = counter()
      id = make_ref()
      stale = view()
      fresh = %View{id: Context.new(), name: "fresh"}

      blocking_handler(count, [{:block, stale}, {:reply, fresh}])

      task = Task.async(fn -> Cached.get(id, :current, Context.new()) end)
      assert_receive {:store_blocked, worker}

      assert :ok = Cached.invalidate(id)
      send(worker, {:release, stale})

      assert {:ok, ^fresh} = Task.await(task)
      assert {:ok, ^fresh} = Cached.get(id, :current, Context.new())
      assert :atomics.get(count, 1) == 2

      assert_receive {:telemetry, _event, %{count: 1}, %{result: :miss}}
      assert_receive {:telemetry, _event, %{count: 1}, %{result: :hit}}
    end

    test "чтение, начатое до invalidate_all/0, не оставляет устаревшее значение" do
      start_cache!()
      id = make_ref()
      stale = view()
      fresh = %View{id: Context.new(), name: "fresh"}

      count = counter()
      blocking_handler(count, [{:block, stale}, {:reply, fresh}])

      task = Task.async(fn -> Cached.get(id, :current, Context.new()) end)
      assert_receive {:store_blocked, worker}

      assert :ok = Cached.invalidate_all()
      send(worker, {:release, stale})

      assert {:ok, ^fresh} = Task.await(task)
      assert {:ok, ^fresh} = Cached.get(id, :current, Context.new())
      assert :atomics.get(count, 1) == 2
    end

    test "второе несовпадение читает store напрямую и не пишет в кеш" do
      start_cache!()
      id = make_ref()
      first = view()
      second = %View{id: Context.new(), name: "second"}
      direct = %View{id: Context.new(), name: "direct"}
      next = %View{id: Context.new(), name: "next"}

      count = counter()
      blocking_handler(count, [{:block, first}, {:block, second}, {:reply, direct}, {:reply, next}])

      task = Task.async(fn -> Cached.get(id, :current, Context.new()) end)

      assert_receive {:store_blocked, first_worker}
      assert :ok = Cached.invalidate(id)
      send(first_worker, {:release, first})

      assert_receive {:store_blocked, second_worker}
      assert :ok = Cached.invalidate(id)
      send(second_worker, {:release, second})

      assert {:ok, ^direct} = Task.await(task)
      assert :atomics.get(count, 1) == 3

      assert {:ok, ^next} = Cached.get(id, :current, Context.new())
      assert :atomics.get(count, 1) == 4
    end
  end

  describe "скоупы" do
    test "результат scope входит в ключ: разные скоупы — разные значения" do
      start_cache!(CachedScoped)
      id = make_ref()
      tenant = Context.new(%{tenant: :a})

      serve(fn :get, [_id, :current, context, opts] ->
        {:ok, %View{id: context, name: "#{Context.find(context, :tenant)}/#{Keyword.get(opts, :timeout)}"}}
      end)

      assert {:ok, %View{name: "a/10"}} = CachedScoped.get(id, :current, tenant, timeout: 10)
      assert {:ok, %View{name: "a/10"}} = CachedScoped.get(id, :current, tenant, timeout: 10)
      assert_received {:store_call, :get, _args}
      refute_received {:store_call, :get, _args}

      assert {:ok, %View{name: "a/20"}} = CachedScoped.get(id, :current, tenant, timeout: 20)
      assert {:ok, %View{name: "b/10"}} = CachedScoped.get(id, :current, Context.new(%{tenant: :b}), timeout: 10)

      assert :ok = CachedScoped.invalidate(id)
      assert {:ok, {_epoch, _gen, _value}} = Cachex.get(CachedScoped.cache(), {CachedScoped, id, {:a, 10}})

      assert {:ok, %View{name: "a/10"}} = CachedScoped.get(id, :current, tenant, timeout: 10)
      assert {:ok, %View{name: "b/10"}} = CachedScoped.get(id, :current, Context.new(%{tenant: :b}), timeout: 10)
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

  defp start_cache!(facade \\ Cached) do
    start_supervised!(%{id: facade.cache(), start: {Cachex, :start_link, [facade.cache()]}})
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

  defp counter, do: :atomics.new(1, [])

  defp blocking_handler(count, steps) do
    test = self()

    Store.put_handler(fn :get, _args ->
      step =
        count
        |> :atomics.add_get(1, 1)
        |> then(&Enum.at(steps, &1 - 1, List.last(steps)))

      case step do
        {:block, _value} ->
          send(test, {:store_blocked, self()})

          receive do
            {:release, released} -> {:ok, released}
          end

        {:reply, value} ->
          {:ok, value}
      end
    end)
  end

  defp not_found do
    Core.Error.domain(__MODULE__, code: :not_found, ns: :fixture, message: "Не найдено")
  end

  defp restore_env(key, nil), do: Application.delete_env(:core, key)
  defp restore_env(key, value), do: Application.put_env(:core, key, value)

  defp env(key), do: Application.get_env(:core, key)
end
