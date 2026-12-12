defmodule Core.TransactTest do
  # Экспортёр span'ов — глобальный ресурс SDK: layering-тест трогает `Core.OtelFixture.attach/0`.
  use Core.DataCase,
    async: false

  import ExUnit.CaptureLog

  alias Core.Config
  alias Core.Context
  alias Core.DAO.Transact
  alias Core.Error
  alias Core.Es
  alias Core.EsFixture
  alias Core.EventFixture
  alias Core.EventFixture.AggID
  alias Core.Outbox
  alias Core.StateStoredFixture
  alias Core.StateStoredFixture.Entity
  alias Core.TestRepo
  alias Core.Version

  require Config
  require Error

  @codec EventFixture.Event.Codec
  @repo Config.repo!(StateStoredFixture.Repo)
  @aggregate_id "01a0b23b-fb87-786a-9ea7-ed1aca28440a"

  defmodule TrackingDao do
    @moduledoc false

    def transact(fun, opts \\ []) do
      send(self(), {:transact, __MODULE__})
      Core.TestRepo.transact(fun, opts)
    end

    def in_transaction?, do: Core.TestRepo.in_transaction?()
  end

  defmodule DelegatingDao do
    @moduledoc false

    # Репозиторий нестандартного DAO (`repo:` у write-репозитория): запросы и транзакция —
    # те же, что у `Core.TestRepo`, но вызов виден тесту.
    defdelegate one(query, opts \\ []), to: Core.TestRepo
    defdelegate all(query, opts \\ []), to: Core.TestRepo
    defdelegate insert(struct, opts \\ []), to: Core.TestRepo
    defdelegate update(struct, opts \\ []), to: Core.TestRepo
    defdelegate delete_all(query, opts \\ []), to: Core.TestRepo
    defdelegate insert_all(schema_or_source, entries, opts \\ []), to: Core.TestRepo
    defdelegate aggregate(query, aggregate, opts \\ []), to: Core.TestRepo
    defdelegate exists?(query, opts \\ []), to: Core.TestRepo

    def transact(fun, opts \\ []) do
      send(self(), {:transact, __MODULE__})
      Core.TestRepo.transact(fun, opts)
    end

    def in_transaction?, do: Core.TestRepo.in_transaction?()
  end

  defmodule DelegatingRepo do
    @moduledoc false

    use Core.Repo,
      only: ~w(get insert update save)a,
      entity: Core.StateStoredFixture.Entity,
      id: Core.EventFixture.AggID
  end

  defmodule DelegatingRepo.Pg do
    @moduledoc false

    alias Core.EventFixture
    alias Core.StateStoredFixture.Child
    alias Core.StateStoredFixture.Entity
    alias Core.StateStoredFixture.Schema

    use Core.Repo.Pg.StateStored,
      behaviour: Core.TransactTest.DelegatingRepo,
      schema: Schema,
      to_entity: &Schema.to_entity!/1,
      to_model: &Schema.to_model!/1,
      to_id: &Schema.dump_id/1,
      query: Schema.base_query(),
      shadow_copy?: true,
      repo: Core.TransactTest.DelegatingDao,
      id: EventFixture.AggID,
      entity: Entity,
      errors: EventFixture.Errors,
      event_codec: EventFixture.Event.Codec,
      outbox: Core.StateStoredFixture.Outbox,
      children: [[schema: Child, fk: :entity_id]]
  end

  defmodule Rename do
    @moduledoc false

    alias Core.Es.Events
    alias Core.EventFixture
    alias Core.StateStoredFixture.Entity
    alias Core.Version

    @doc "Переименовать агрегат с событием `closed` на следующей версии."
    @spec entity(Entity.t(), String.t()) :: Entity.t()

    def entity(%Entity{} = entity, name) do
      version = Version.value(entity.version) + 1
      event = EventFixture.in_stream(EventFixture.closed(), entity.id, version)

      %{entity | name: name, version: Version.new!(version), events: Events.new([event])}
    end
  end

  defmodule Subject do
    @moduledoc false

    use Core.Transact

    @transact []
    def in_transaction?, do: {:ok, Core.TestRepo.in_transaction?()}

    @transact []
    def returns_ok, do: :ok

    @transact []
    def returns_ok_tuple(value), do: {:ok, value}

    @transact []
    def returns_error(reason), do: {:error, reason}

    # Тело подставляет тест: так в транзакцию попадают счётчики отказов и записи в БД.
    @transact []
    def delegated, do: Process.get(:transact_body).()

    @transact retries: 2
    def retrying, do: Process.get(:transact_body).()

    @transact dao: Core.TransactTest.TrackingDao
    def on_dao, do: Process.get(:transact_body).()

    @transact dao: Core.TransactTest.TrackingDao
    defp private(value), do: {:ok, value}

    def call_private(value), do: private(value)

    @transact dao: Core.TransactTest.TrackingDao
    def multiple(:first, value), do: {:ok, {:first, value}}
    def multiple(:second, value), do: {:ok, {:second, value}}
  end

  defmodule StateStoredSubject do
    @moduledoc false

    use Core.Transact

    alias Core.StateStoredFixture.Entity

    require Core.Config

    @repo Core.Config.repo!(Core.StateStoredFixture.Repo)

    @transact []
    def rename(id, name, outcome, %Core.Context{} = context) do
      with {:ok, %Entity{} = entity} <- @repo.get(id, :current, context),
           {:ok, written} <- @repo.update(Core.TransactTest.Rename.entity(entity, name), context) do
        case outcome do
          :ok -> {:ok, written}
          :fail -> {:error, :rejected}
        end
      end
    end
  end

  defmodule DelegatingSubject do
    @moduledoc false

    use Core.Transact

    alias Core.StateStoredFixture.Entity

    @repo Core.TransactTest.DelegatingRepo.Pg

    @transact dao: Core.TransactTest.DelegatingDao
    def rename(id, name, %Core.Context{} = context) do
      with {:ok, %Entity{} = entity} <- @repo.get(id, :current, context),
           do: @repo.update(Core.TransactTest.Rename.entity(entity, name), context)
    end
  end

  defmodule Layered do
    @moduledoc false

    use Core.Options
    use Core.Otel.Span
    use Core.Transact

    require Core.Error

    @opts_schema [size: [type: :pos_integer, default: 1, doc: "Размер."]]

    @doc """
    Проверить слои аннотаций.

    ## Опции

    #{Core.Options.docs(@opts_schema)}
    """
    @span []
    @transact retries: 2, dao: Core.TransactTest.TrackingDao
    def run(value, opts \\ []) do
      attempt = Process.get(:layered_attempts, 0) + 1
      Process.put(:layered_attempts, attempt)
      send(self(), {:attempt, attempt, Core.TestRepo.in_transaction?()})

      if attempt <= 2 do
        {:error,
         Core.Error.domain(
           code: :version_mismatch,
           ns: :es,
           message: "Версия агрегата не совпадает с ожидаемой",
           detail: %{aggregate_id: "id", expected: 2, actual: 1, source: :storage}
         )}
      else
        {:ok, {value, opts[:size]}}
      end
    end
  end

  describe "транзакция" do
    test "тело исполняется в транзакции" do
      assert Subject.in_transaction?() == {:ok, true}
    end

    test "результат тела не меняется" do
      assert Subject.returns_ok() == :ok
      assert Subject.returns_ok_tuple(:value) == {:ok, :value}
      assert Subject.returns_error(:expired) == {:error, :expired}
    end

    test "неудачная попытка откатывается целиком" do
      Process.put(:transact_body, fn ->
        :ok = write_row("попытка")
        {:error, :rejected}
      end)

      assert Subject.delegated() == {:error, :rejected}
      assert names() == []
    end

    test "исключение пробрасывается и откатывается" do
      Process.put(:transact_body, fn ->
        :ok = write_row("попытка")
        raise "boom"
      end)

      assert_raise RuntimeError, "boom", fn -> Subject.delegated() end
      assert names() == []
    end
  end

  describe "повтор" do
    test "отказ хранилища — повтор новой транзакцией до успеха, debug на каждый повтор" do
      Process.put(:transact_body, refusing(2, :storage))

      log = capture_at(:debug, fn -> assert Subject.retrying() == :ok end)

      assert log =~ "retry=1"
      assert log =~ "retry=2"
      refute log =~ "retry=3"

      assert_received {:attempt, true}
      assert_received {:attempt, true}
      assert_received {:attempt, true}
      refute_received {:attempt, _}
    end

    test "исчерпание retries: — warning и ошибка последней попытки" do
      Process.put(:transact_body, refusing(3, :storage))

      log =
        capture_log(fn ->
          assert {:error, %Error{code: :version_mismatch}} = Subject.retrying()
        end)

      assert log =~ "повторы после отказа записи исчерпаны"
      assert log =~ "retries=2"
    end

    test "сверка ожидаемой версии — без повтора" do
      Process.put(:transact_body, refusing(1, :expected))

      log =
        capture_at(:debug, fn ->
          assert {:error, %Error{code: :version_mismatch}} = Subject.retrying()
        end)

      refute log =~ "повтор"
    end
  end

  describe "dao:" do
    test "транзакция идёт на заданном репозитории" do
      Process.put(:transact_body, fn -> {:ok, Core.TestRepo.in_transaction?()} end)

      assert Subject.on_dao() == {:ok, true}
      assert_received {:transact, TrackingDao}
    end

    test "вложенный вызов внутри открытой транзакции — ArgumentError с меткой runtime" do
      Process.put(:transact_body, fn -> {:ok, Core.TestRepo.in_transaction?()} end)

      assert_raise ArgumentError, ~r/Es\.Transact: run вызван внутри транзакции/, fn ->
        Transact.run(TestRepo, fn -> Subject.on_dao() end)
      end
    end
  end

  describe "defp и клаузы" do
    test "defp аннотируется без @doc" do
      assert Subject.call_private(:value) == {:ok, :value}
      assert_received {:transact, TrackingDao}
    end

    test "несколько клауз — обёрнута каждая" do
      assert Subject.multiple(:first, 1) == {:ok, {:first, 1}}
      assert Subject.multiple(:second, 2) == {:ok, {:second, 2}}

      assert_received {:transact, TrackingDao}
      assert_received {:transact, TrackingDao}
    end
  end

  describe "state-stored" do
    test "get → update в одной аннотированной функции" do
      id = insert_entity()

      assert {:ok, written} = StateStoredSubject.rename(id, "Новое", :ok, Context.new())
      assert written.name == "Новое"

      assert {:ok, %Entity{name: "Новое", version: version}} = @repo.get(id, :current, Context.new())
      assert Version.value(version) == 2
      assert length(Es.Store.Test.events!(@codec, id)) == 2
      assert length(outbox_names(id)) == 2
    end

    test "откат строки, событий и outbox при {:error, _} после записи" do
      id = insert_entity()

      assert StateStoredSubject.rename(id, "Новое", :fail, Context.new()) == {:error, :rejected}

      assert {:ok, %Entity{name: "Приёмка", version: version}} = @repo.get(id, :current, Context.new())
      assert Version.value(version) == 1
      assert length(Es.Store.Test.events!(@codec, id)) == 1
      assert length(outbox_names(id)) == 1
    end

    test "repo: у write-репозитория — аннотация с тем же dao:" do
      id = AggID.new()
      created = EventFixture.in_stream(EventFixture.created(), id, 1)

      assert {:ok, _} = DelegatingRepo.Pg.insert(state_entity(id, 1, [created]), Context.new())
      flush_messages()

      assert {:ok, written} = DelegatingSubject.rename(id, "Новое", Context.new())

      assert written.name == "Новое"
      assert_received {:transact, DelegatingDao}
    end
  end

  describe "слои" do
    setup do
      :ok = Core.OtelFixture.attach()
      :ok
    end

    test "схема опций проверяется до транзакции, span один на команду и покрывает повторы" do
      assert Layered.run(:value, size: 5) == {:ok, {:value, 5}}

      assert_received {:attempt, 1, true}
      assert_received {:attempt, 2, true}
      assert_received {:attempt, 3, true}

      spans = Core.OtelFixture.drain()

      assert [%{name: "Core.TransactTest.Layered.run/2"}] =
               Enum.filter(spans, &(&1.name == "Core.TransactTest.Layered.run/2"))
    end

    test "невалидные опции — ArgumentError до транзакции и span'а" do
      assert_raise ArgumentError, ~r/Layered\.run\/2: invalid value for :size option/, fn ->
        Layered.run(:value, size: 0)
      end

      refute_received {:attempt, _, _}
      refute_received {:transact, TrackingDao}
      assert Core.OtelFixture.drain() == []
    end
  end

  describe "значение" do
    test "чтение @transact без значения не аннотирует" do
      module = "Core.TransactTest.CompiledBare#{System.unique_integer([:positive])}"

      Code.compile_string("""
      defmodule #{module} do
        @moduledoc false
        use Core.Transact

        _ = @transact
        def run do
          {1, nil} =
            Core.TestRepo.insert_all(Core.EsFixture.Projection.Row, [
              %{
                aggregate_type: "transact",
                aggregate_id: Ecto.UUID.generate(),
                name: "без аннотации",
                closed: false
              }
            ])

          {:error, :rejected}
        end
      end
      """)

      compiled = Module.concat([module])

      assert compiled.run() == {:error, :rejected}
      assert names() == ["без аннотации"]
    end
  end

  describe "ошибки сборки" do
    test "форма значения" do
      for value <- ["nil", "123", ~s|"retries"|, "{:retries, 1}"] do
        assert_compile_error(~r/^Transact: f\/1: @transact: ожидается keyword-список опций/, """
        @transact #{value}
        def f(value), do: value
        """)
      end
    end

    test "неизвестный ключ" do
      assert_compile_error(~r/^Transact: f\/1: @transact: unknown options \[:limit\]/, """
      @transact limit: 1
      def f(value), do: value
      """)
    end

    test "retries: 0" do
      assert_compile_error(~r/^Transact: f\/1: @transact: invalid value for :retries option/, """
      @transact retries: 0
      def f(value), do: value
      """)
    end

    test "опции у use" do
      module = "Core.TransactTest.CompiledUse#{System.unique_integer([:positive])}"

      assert_raise CompileError, ~r/^Transact: неизвестные опции: \[:retries\]$/, fn ->
        Code.compile_string("""
        defmodule #{module} do
          use Core.Transact, retries: 5
        end
        """)
      end
    end

    test "над defmacro" do
      assert_compile_error(~r/^Transact: m\/1: @transact стоит над defmacro: аннотация — только у def, defp$/, """
      @transact []
      defmacro m(value), do: value
      """)
    end

    test "над defdelegate" do
      assert_compile_error(~r/^Transact: f\/1: @transact стоит над def, раскрытым мимо движка/, """
      @transact []
      defdelegate f(value), to: Keyword, as: :keys
      """)
    end

    test "перед второй клаузой" do
      assert_compile_error(~r/^Transact: f\/1: @transact ставится перед первой клаузой функции$/, """
      def f(:first), do: :first

      @transact []
      def f(:second), do: :second
      """)
    end

    test "висячий атрибут" do
      assert_compile_error(~r/^Transact: @transact: висячий атрибут: за ним нет def$/, """
      @transact []
      """)
    end

    test "defp без @doc собирается" do
      module = "Core.TransactTest.CompiledPrivate#{System.unique_integer([:positive])}"

      Code.compile_string("""
      defmodule #{module} do
        @moduledoc false
        use Core.Transact

        @transact []
        defp run(value), do: {:ok, {value, Core.TestRepo.in_transaction?()}}

        def call(value), do: run(value)
      end
      """)

      compiled = Module.concat([module])

      assert compiled.call(:value) == {:ok, {:value, true}}
    end
  end

  # Тело попытки: первые `count` раз отказывает отказом `source`, дальше — `:ok`. Счётчик
  # переживает откат транзакции — он в процессе, а не в базе.
  defp refusing(count, source) do
    counter = :atomics.new(1, [])
    :atomics.put(counter, 1, count)
    test = self()

    fn ->
      send(test, {:attempt, Core.TestRepo.in_transaction?()})

      if :atomics.sub_get(counter, 1, 1) >= 0,
        do: {:error, version_mismatch(mismatch_detail(source))},
        else: :ok
    end
  end

  defp mismatch_detail(source),
    do: %{aggregate_id: @aggregate_id, expected: 2, actual: 1, source: source}

  defp version_mismatch(detail) do
    Error.domain(
      code: :version_mismatch,
      ns: :es,
      message: "Версия агрегата не совпадает с ожидаемой",
      detail: detail
    )
  end

  defp insert_entity do
    id = AggID.new()
    created = EventFixture.in_stream(EventFixture.created(), id, 1)

    assert {:ok, _} = @repo.insert(state_entity(id, 1, [created]), Context.new())
    id
  end

  defp state_entity(id, version, events) do
    %Entity{
      id: id,
      version: Version.new!(version),
      name: "Приёмка",
      children: %{"first" => "Первая"},
      events: Es.Events.new(events)
    }
  end

  defp outbox_names(id) do
    key = Config.codec().dump(id)

    TestRepo.all(from(r in Outbox.Repo.Pg.Schema, where: r.key == ^key, select: r.name))
  end

  defp write_row(name) do
    row = %{
      aggregate_type: "transact",
      aggregate_id: Ecto.UUID.generate(),
      name: name,
      closed: false
    }

    {1, nil} = TestRepo.insert_all(EsFixture.Projection.Row, [row])
    :ok
  end

  defp names, do: TestRepo.all(from(r in EsFixture.Projection.Row, select: r.name))

  defp flush_messages do
    receive do
      _ -> flush_messages()
    after
      0 -> :ok
    end
  end

  # Уровень логов тестов — `:warning`: `debug` модуля виден только с его уровнем.
  defp capture_at(level, fun) do
    Logger.put_module_level(Es.Transact, level)

    try do
      capture_log(fun)
    after
      Logger.delete_module_level(Es.Transact)
    end
  end

  defp assert_compile_error(message, body) do
    assert_raise CompileError, message, fn -> compile(body) end
  end

  defp compile(body) do
    module = "Core.TransactTest.Compiled#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{module} do
      @moduledoc false
      use Core.Transact

    #{body}
    end
    """)
  end
end
