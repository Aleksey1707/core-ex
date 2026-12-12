defmodule Core.Es.ProjectionTest do
  # Блокировка пачки и строка чекпоинта держатся до конца sandbox-транзакции теста, экспортёр
  # span'ов — глобальный ресурс SDK.
  use Core.DataCase,
    async: false

  import Core.EsAggregateRepoContract, only: [close: 0, dump: 1, freeze: 0, open: 1, write!: 3]
  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias Core.Config
  alias Core.Context
  alias Core.DAO.Transact
  alias Core.Error
  alias Core.Es
  alias Core.Es.Personal
  alias Core.EsFixture
  alias Core.EsFixture.Account
  alias Core.EventFixture
  alias Core.Otel
  alias Core.OtelFixture
  alias Core.StateStoredFixture
  alias Core.StateStoredFixture.Entity
  alias Core.Version
  alias Ecto.Adapters.SQL.Sandbox

  require Config

  @projection EsFixture.Projection
  @account_repo Config.repo!(Account.Repo)
  @entity_repo Config.repo!(StateStoredFixture.Repo)

  # Версия выше любых реальных миграций: иначе Ecto предупреждает о порядке отката.
  @test_migration_version 20_991_231_235_959

  defmodule Stranger.Event.Done do
    @moduledoc false

    use Core.Es.Event,
      family: Core.EsFixture.Account.Event.Opened,
      payload: nil
  end

  defmodule Twin.Family do
    @moduledoc false

    use Core.Es.Event.Family,
      aggregate: Core.StateStoredFixture.Entity,
      aggregate_id: Core.EventFixture.AggID,
      by: Core.EventFixture.ActorID,
      codec: Core.Es.ProjectionTest.Twin.Event.Codec

    @type t :: Core.Es.ProjectionTest.Twin.Event.Done.t() | Core.Es.ProjectionTest.Twin.Event.Stray.t()
  end

  defmodule Twin.Event do
    @moduledoc false

    defmodule Done do
      @moduledoc false

      use Core.Es.Event,
        family: Core.Es.ProjectionTest.Twin.Family,
        payload: nil
    end

    defmodule Stray do
      @moduledoc false

      use Core.Es.Event,
        family: Core.Es.ProjectionTest.Twin.Family,
        payload: nil
    end
  end

  defmodule Twin.Event.Codec do
    @moduledoc false

    use Core.Es.Event.Codec,
      family: Core.Es.ProjectionTest.Twin.Family,
      type: "account",
      tags: %{Core.Es.ProjectionTest.Twin.Event.Done => "twin.done"}
  end

  defmodule Loose.Owner do
    @moduledoc false

    defstruct [:id]
  end

  defmodule Loose.Family do
    @moduledoc false

    use Core.Es.Event.Family,
      aggregate: Core.Es.ProjectionTest.Loose.Owner,
      aggregate_id: Core.EsFixture.Account.ID,
      by: Core.EsFixture.UserID,
      codec: Core.Es.ProjectionTest.Loose.Events.Codec

    @type t :: Core.Es.ProjectionTest.Loose.Events.Done.t()
  end

  defmodule Loose.Events do
    @moduledoc false

    defmodule Done do
      @moduledoc false

      use Core.Es.Event,
        family: Core.Es.ProjectionTest.Loose.Family,
        payload: nil
    end
  end

  defmodule Loose.Events.Codec do
    @moduledoc false

    use Core.Es.Event.Codec,
      family: Core.Es.ProjectionTest.Loose.Family,
      type: "loose",
      tags: %{Core.Es.ProjectionTest.Loose.Events.Done => "loose.done"}
  end

  defmodule RaisingClear do
    @moduledoc false

    use Core.Es.Projection,
      name: "raising_clear",
      events: [Core.EsFixture.Account.Event.Opened],
      version: 2

    @impl true
    def project(_event), do: :ok

    @impl true
    def clear, do: raise(ArgumentError, "очистка сломана")
  end

  defmodule FailingClear do
    @moduledoc false

    require Core.Error

    use Core.Es.Projection,
      name: "failing_clear",
      events: [Core.EsFixture.Account.Event.Opened],
      version: 2

    @impl true
    def project(_event), do: :ok

    # Очистка успевает стереть строки read-модели до отказа: откат пачки их возвращает.
    @impl true
    def clear do
      {_count, nil} = Core.TestRepo.delete_all(Core.EsFixture.Projection.Row)
      {:error, Core.Error.app(code: :clear_failed, ns: :fake)}
    end
  end

  defmodule MovingCheckpoint do
    @moduledoc false

    use Core.Es.Projection,
      name: "moving_checkpoint",
      events: [Core.EsFixture.Account.Event.Opened]

    # Строка своего чекпоинта меняется в обход пачки: CAS по прочитанной строке её не находит.
    @impl true
    def project(_event) do
      sql = "UPDATE es_checkpoints SET version = version + 1 WHERE name = $1"
      %Postgrex.Result{num_rows: 1} = Core.TestRepo.query!(sql, ["moving_checkpoint"])
      :ok
    end

    @impl true
    def clear, do: :ok
  end

  defmodule Bumped do
    @moduledoc false

    # `EsFixture.Projection` новой выкладки: то же имя и read-модель, версия выше.
    use Core.Es.Projection,
      name: "es_fixture",
      events: [
        Core.EsFixture.Account.Event.Opened,
        Core.EsFixture.Account.Event.Closed,
        Core.EventFixture.Event.Created,
        Core.EventFixture.Event.Closed
      ],
      version: 2

    @impl true
    defdelegate project(event), to: Core.EsFixture.Projection

    @impl true
    defdelegate clear, to: Core.EsFixture.Projection
  end

  defmodule DeleteCheckpoint do
    @moduledoc false

    use Ecto.Migration

    def change, do: Core.Es.Migration.delete_checkpoint("es_fixture")
  end

  describe "use" do
    test "объявление: имя, версия по умолчанию, события и потоки по типам агрегатов" do
      declaration = @projection.__es_projection__()

      assert declaration.name == "es_fixture"
      assert declaration.version == 1
      assert declaration.dao == Core.TestRepo
      assert declaration.codec == Config.codec()

      assert declaration.events == [
               Account.Event.Opened,
               Account.Event.Closed,
               Account.Event.HolderSet,
               EventFixture.Event.Created,
               EventFixture.Event.Closed,
               Personal.Event.KeyDestroyed
             ]

      assert declaration.streams == %{
               "account" => %{
                 codec: Account.Event.Codec,
                 tags: MapSet.new(["account.opened", "account.closed", "account.holder_set"])
               },
               "fixture" => %{
                 codec: EventFixture.Event.Codec,
                 tags: MapSet.new(["fixture.created", "fixture.closed"])
               },
               "core.subject" => %{
                 codec: Personal.Event.Codec,
                 tags: MapSet.new(["core.subject.key_destroyed"])
               }
             }
    end

    test "без project/1 или clear/0 — CompileError" do
      assert_raise CompileError, ~r/обязан объявить project\/1/, fn ->
        compile!(NoProject, [], quote(do: def(clear, do: :ok)))
      end

      assert_raise CompileError, ~r/обязан объявить clear\/0/, fn ->
        compile!(NoClear, [], quote(do: def(project(_event), do: :ok)))
      end
    end

    test "семейство событий в events: — все модули событий его кодека" do
      {{:module, family, _binary, _term}, _binding} =
        compile!(Family, events: [Account.Event, Personal.Event.KeyDestroyed])

      declaration = family.__es_projection__()

      assert declaration.events == [
               Account.Event.Closed,
               Account.Event.Frozen,
               Account.Event.HolderSet,
               Account.Event.Opened,
               Account.Event.Renamed,
               Account.Event.Verified,
               Personal.Event.KeyDestroyed
             ]

      assert %{"account" => %{tags: tags}} = declaration.streams

      assert tags ==
               MapSet.new(~w(account.opened account.renamed account.holder_set account.frozen account.closed
                             account.verified))
    end

    test "событие вместе со своим семейством — CompileError с именем семейства" do
      assert_raise CompileError,
                   ~r/Account\.Event\.Opened уже входит в семейство Core\.EsFixture\.Account\.Event$/,
                   fn ->
                     compile!(FamilyTwice, events: [Account.Event.Opened, Account.Event, Personal.Event.KeyDestroyed])
                   end
    end

    test "семейство с полем subject: без события уничтожения ключа — CompileError" do
      assert_raise CompileError, ~r/HolderSet.*subject:.*KeyDestroyed.*personal: false/s, fn ->
        compile!(FamilyUnsigned, events: [Account.Event])
      end
    end

    test "семейство, чей codec: не кодек этого семейства, — CompileError" do
      compile_family!(Orphan, "Core.EventFixture.Event.Codec")

      assert_raise CompileError,
                   ~r/семейство .*Orphan\.Family объявляет codec: .*EventFixture\.Event\.Codec — не кодек событий этого/,
                   fn ->
                     compile!(Orphan, events: [Core.Es.ProjectionTest.Orphan.Family])
                   end
    end

    test "событие, чей family: не семейство, — CompileError" do
      assert_raise CompileError,
                   ~r/Stranger\.Event\.Done — событие вне семейства: family: .*Opened — не семейство событий/,
                   fn ->
                     compile!(Stranger, events: [Stranger.Event.Done])
                   end
    end

    test "кодек и агрегат — ссылками семейства, а не по имени модуля" do
      {{:module, loose, _binary, _term}, _binding} =
        compile!(LooseLayout, events: [Account.Event.Opened, Loose.Events.Done])

      assert %{"loose" => %{codec: Loose.Events.Codec}} = loose.__es_projection__().streams
    end

    test "два владельца потока с общим ID — clauses await различаются агрегатом" do
      {{:module, shared, _binary, _term}, _binding} =
        compile!(SharedID, events: [Account.Event.Opened, Loose.Events.Done])

      id = Account.ID.new()

      for aggregate <- [Account, Loose.Owner] do
        assert_raise RuntimeError, ~r/дерево проекций не запущено/, fn -> shared.await(aggregate, id, 100) end
      end

      assert_raise FunctionClauseError, fn -> shared.await(EventFixture, id, 100) end
    end

    test "codec: семейства не кодек с type: — CompileError" do
      compile_family!(Untyped, "Core.Es.ProjectionTest.Untyped.Codec")
      Code.compile_string("defmodule Core.Es.ProjectionTest.Untyped.Codec, do: nil", __ENV__.file)

      assert_raise CompileError,
                   ~r/Untyped\.Codec события .* не кодек событий с type: .*codec: семейства .*Untyped\.Family/,
                   fn ->
                     compile!(Untyped, events: [Core.Es.ProjectionTest.Untyped.Done])
                   end
    end

    test "codec: семейства не найден — CompileError" do
      compile_family!(Lone, "Core.Es.ProjectionTest.Lone.Codec")

      assert_raise CompileError,
                   ~r/кодек .*Lone\.Codec события .*Lone\.Done не найден — codec: семейства .*Lone\.Family/,
                   fn ->
                     compile!(Lone, events: [Core.Es.ProjectionTest.Lone.Done])
                   end
    end

    test "codec: семейства — кодек другого семейства — CompileError" do
      compile_family!(Alien, "Core.EventFixture.Event.Codec")

      error =
        assert_raise CompileError, fn ->
          compile!(Alien, events: [Core.Es.ProjectionTest.Alien.Done])
        end

      assert error.description =~ ~r/семейство .*Alien\.Family события .*Alien\.Done объявляет codec: /
      assert error.description =~ ~r/EventFixture\.Event\.Codec — кодек семейства Core\.EventFixture\.Event$/
    end

    test "событие не из tags: своего кодека — CompileError" do
      assert_raise CompileError, ~r/Twin\.Event\.Stray не объявлен в tags:/, fn ->
        compile!(Stray, events: [Twin.Event.Stray])
      end
    end

    test "два кодека одного типа агрегата — CompileError" do
      assert_raise CompileError, ~r/тип агрегата "account" у двух кодеков/, fn ->
        compile!(TwinType, events: [Account.Event.Opened, Twin.Event.Done])
      end
    end

    test "не модуль события — CompileError" do
      assert_raise CompileError, ~r/AggID — не модуль события/, fn ->
        compile!(NotEvent, events: [EventFixture.AggID])
      end

      assert_raise CompileError, ~r/ожидается модуль события, получено "account"/, fn ->
        compile!(NotModule, events: ["account"])
      end
    end

    test "events: пустой или с повтором — CompileError" do
      assert_raise CompileError, ~r/events: ожидается непустой список/, fn ->
        compile!(NoEvents, events: [])
      end

      assert_raise CompileError, ~r/events: модули объявлены дважды/, fn ->
        compile!(Twice, events: [Account.Event.Opened, Account.Event.Opened])
      end
    end

    test "version: не целое ≥ 1 — CompileError" do
      for version <- [0, "1", 1.5] do
        assert_raise CompileError, ~r/version: ожидается целое ≥ 1/, fn ->
          compile!(BadVersion, version: version)
        end
      end
    end

    test "name: не непустая строка — CompileError" do
      for name <- ["", :es_fixture] do
        assert_raise CompileError, ~r/name: ожидается непустая строка/, fn ->
          compile!(BadName, name: name)
        end
      end
    end

    test "событие с полем subject: — событие уничтожения ключа или personal: false" do
      {{:module, signed, _binary, _term}, _binding} =
        compile!(Signed, events: [Account.Event.HolderSet, Personal.Event.KeyDestroyed])

      assert %{"core.subject" => %{codec: Personal.Event.Codec, tags: tags}} = signed.__es_projection__().streams
      assert tags == MapSet.new(["core.subject.key_destroyed"])

      compile!(Unpersonal, events: [Account.Event.HolderSet], personal: false)
    end

    test "вложенное ПДн-место без места верхнего уровня — тоже уничтожение или personal: false" do
      assert_raise CompileError, ~r/ContactAdded.*KeyDestroyed.*personal: false/s, fn ->
        compile!(UnsignedNested, events: [Core.PersonalBrokenFixture.Event.ContactAdded])
      end

      compile!(UnpersonalNested, events: [Core.PersonalBrokenFixture.Event.ContactAdded], personal: false)
    end

    test "событие с полем subject: без события уничтожения ключа и personal: false — CompileError" do
      assert_raise CompileError, ~r/HolderSet.*subject:.*KeyDestroyed.*personal: false/s, fn ->
        compile!(Unsigned, events: [Account.Event.Opened, Account.Event.HolderSet])
      end
    end

    test "событие уничтожения ключа вместе с personal: false — CompileError" do
      assert_raise CompileError, ~r/personal: false вместе с Core\.Es\.Personal\.Event\.KeyDestroyed/, fn ->
        compile!(Both, events: [Account.Event.HolderSet, Personal.Event.KeyDestroyed], personal: false)
      end
    end

    test "personal: false без событий с полями subject: — CompileError" do
      assert_raise CompileError, ~r/personal: false не нужна/, fn ->
        compile!(NeedlessPersonal, personal: false)
      end
    end

    test "personal: не false — CompileError" do
      for personal <- [true, :no] do
        assert_raise CompileError, ~r/^Es\.Projection: personal: ожидается false, получено #{inspect(personal)}$/, fn ->
          compile!(BadPersonal, events: [Account.Event.HolderSet], personal: personal)
        end
      end
    end

    test "нет обязательных и неизвестная опция — CompileError" do
      assert_raise CompileError, ~r/нет обязательных опций: \[:events\]/, fn ->
        compile!(NoEventsOpt, events: :__drop__)
      end

      assert_raise CompileError, ~r/^Es\.Projection: неизвестные опции: \[:batch_size\]$/, fn ->
        compile!(UnknownOpt, batch_size: 10)
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Es\.Projection: неизвестные опции: \[:evnets\]$/, fn ->
        expand!(name: "compile_test", events: [Account.Event.Opened], evnets: [])
      end
    end

    test "events: — при раскрытии" do
      assert_raise CompileError, ~r/^Es\.Projection: events: .*Account\.Event\.Opened уже входит в семейство/, fn ->
        expand!(name: "compile_test", events: [Account.Event, Account.Event.Opened])
      end
    end

    test "модуль события, вложенный в проекцию, — при раскрытии не собран" do
      assert_raise CompileError, ~r/^Es\.Projection: events: модуль .*Nested\.Done не найден или не собран/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.ProjectionTest.Nested do
              defmodule Done do
                use Core.Es.Event,
                  family: Core.EsFixture.Account.Event,
                  payload: nil
              end

              use Core.Es.Projection,
                name: "nested",
                events: [Core.Es.ProjectionTest.Nested.Done]

              def project(_event), do: :ok
              def clear, do: :ok
            end
          end
        )
      end
    end

    test "атрибут в опции — «ожидается литерал»" do
      attrs = [name: quote(do: @name), events: quote(do: @events), version: quote(do: @version)]

      for {key, value} <- attrs ++ [repo: quote(do: @repo), codec: quote(do: @codec)] do
        assert_raise CompileError, ~r/^Es\.Projection: #{key}: ожидается литерал, получено @#{key}$/, fn ->
          compile!(AttrOpt, [{key, value}])
        end
      end

      assert_raise CompileError, ~r/^Es\.Projection: personal: ожидается литерал, получено @personal$/, fn ->
        compile!(AttrPersonal, events: [Account.Event.HolderSet], personal: quote(do: @personal))
      end
    end
  end

  describe "run_once/2" do
    test "первая пачка — старт с начала: clear/0 и чекпоинт в начале истории со своей версией" do
      insert_row!("account", Account.ID.new(), "Сирота")

      log = capture_info(fn -> assert :processed = Es.Projection.run_once(@projection) end)

      assert rows() == []

      assert checkpoint!() == %{
               xid: nil,
               number: nil,
               version: 1,
               target_xid: nil,
               target_number: nil
             }

      assert log =~ "старт с начала истории: projection=es_fixture from_version=nil to_version=1"

      # событий нет — цель пуста, и пересборку завершает та же пачка
      assert log =~ "цель пересборки достигнута: projection=es_fixture version=1"
      assert :idle = Es.Projection.run_once(@projection)
    end

    test "события после чекпоинта пачками до batch_size" do
      ids = for _ <- 1..3, do: Account.ID.new()
      Enum.each(ids, &write!(@account_repo, &1, [open("Счёт")]))

      assert :processed = Es.Projection.run_once(@projection, batch_size: 2)
      assert :processed = Es.Projection.run_once(@projection, batch_size: 2)
      assert length(rows()) == 2
      assert :processed = Es.Projection.run_once(@projection, batch_size: 2)
      assert length(rows()) == 3
      assert :idle = Es.Projection.run_once(@projection, batch_size: 2)
    end

    test "неизвестная опция — ArgumentError до пачки" do
      assert_raise ArgumentError, ~r/^Core\.Es\.Projection\.run_once\/2: unknown options \[:batch\]/, fn ->
        Es.Projection.run_once(@projection, batch: 2)
      end
    end

    test "тег, известный кодеку, но не объявленный, — пропуск без загрузки, чекпоинт движется" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт"), freeze()])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()

      insert_event!(account, 3, "account.renamed", %{"name" => ""})

      assert :processed = Es.Projection.run_once(@projection)
      assert :idle = Es.Projection.run_once(@projection)
      assert rows() == [{"account", dump(account), "Счёт", false}]
      refute checkpoint!() == checkpoint
    end

    test "тег источника upcasts: объявленного модуля — апкаст и project/1" do
      account = Account.ID.new()
      insert_event!(account, 1, "account.opened.v1", %{"title" => "Старое имя"})

      assert :ok = Es.Projection.Test.run_until_idle(@projection)

      assert rows() == [{"account", dump(account), "Старое имя", false}]
    end

    test "объявленный тег с нечитаемой нагрузкой — ошибка загрузки без сдвига чекпоинта" do
      insert_event!(Account.ID.new(), 1, "account.opened", %{"name" => ""})
      assert :processed = Es.Projection.run_once(@projection)
      checkpoint = checkpoint!()

      assert {:error, %Error{kind: :domain}} = Es.Projection.run_once(@projection)
      assert checkpoint!() == checkpoint
    end

    test "тег, неизвестный кодеку, — :unknown_event_type без сдвига чекпоинта" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      insert_event!(account, 2, "account.unknown", nil)
      assert :processed = Es.Projection.run_once(@projection)
      checkpoint = checkpoint!()

      assert {:error, %Error{code: :unknown_event_type}} = Es.Projection.run_once(@projection)
      assert {:error, %Error{code: :unknown_event_type}} = Es.Projection.run_once(@projection)
      assert checkpoint!() == checkpoint
      assert rows() == []
    end

    test "{:error, _} project/1 — откат пачки; после починки read-модели события не потеряны" do
      account = Account.ID.new()
      entity = EventFixture.AggID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()
      TestRepo.delete_all(EsFixture.Projection.Row)

      insert_entity!(entity, "Агрегат")
      write!(@account_repo, account, [close()])

      assert {:error, %Error{kind: :app, ns: :es_fixture, code: :stream_not_found}} =
               Es.Projection.run_once(@projection)

      assert rows() == []
      assert checkpoint!() == checkpoint

      insert_row!("account", account, "Счёт")
      assert :ok = Es.Projection.Test.run_until_idle(@projection)

      assert Enum.sort(rows()) == [
               {"account", dump(account), "Счёт", true},
               {"fixture", dump(entity), "Агрегат", false}
             ]
    end

    test "исключение project/1 — прикладная ошибка с модулем исключения, текст — в warning" do
      entity = EventFixture.AggID.new()
      insert_entity!(entity, "Агрегат")
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()
      TestRepo.delete_all(EsFixture.Projection.Row)
      close_entity!(entity, "Агрегат")

      log =
        capture_log(fn ->
          assert {:error, %Error{kind: :app, ns: :es, code: :projection_raised} = error} =
                   Es.Projection.run_once(@projection)

          assert error.message == nil

          assert error.detail == %{
                   projection: "es_fixture",
                   callback: :project,
                   exception: MatchError
                 }
        end)

      assert log =~ "projection=es_fixture callback=project"
      assert log =~ "MatchError"
      assert checkpoint!() == checkpoint
    end

    test "ошибка и исключение clear/0 — откат: строка чекпоинта не записана" do
      assert {:error, %Error{code: :clear_failed}} = Es.Projection.run_once(FailingClear)
      assert checkpoint!("failing_clear") == nil

      log =
        capture_log(fn ->
          assert {:error, %Error{code: :projection_raised} = error} =
                   Es.Projection.run_once(RaisingClear)

          assert error.detail == %{
                   projection: "raising_clear",
                   callback: :clear,
                   exception: ArgumentError
                 }
        end)

      assert log =~ "очистка сломана"
      assert checkpoint!("raising_clear") == nil
    end

    test "пачку проекции держит другое соединение — :locked" do
      assert :processed = Es.Projection.run_once(@projection)

      assert :locked = in_other_connection(fn -> Es.Projection.run_once(@projection) end)
    end

    test "строка чекпоинта изменилась в обход пачки — :checkpoint_conflict и откат" do
      write!(@account_repo, Account.ID.new(), [open("Счёт")])
      assert :processed = Es.Projection.run_once(MovingCheckpoint)

      assert {:error, %Error{kind: :app, ns: :es, code: :checkpoint_conflict}} =
               Es.Projection.run_once(MovingCheckpoint)

      assert %{xid: nil, number: nil, version: 1} = checkpoint!("moving_checkpoint")
    end

    test "внутри транзакции — ArgumentError" do
      assert_raise ArgumentError, ~r/внутри транзакции/, fn ->
        Transact.run(TestRepo, fn -> Es.Projection.run_once(@projection) end)
      end
    end
  end

  describe "пересборка" do
    test "ручной DELETE строки чекпоинта — старт с начала и прогон истории заново" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      %{xid: xid, number: number} = checkpoint!()
      TestRepo.query!("DELETE FROM es_checkpoints WHERE name = $1", ["es_fixture"])

      log = capture_info(fn -> assert :processed = Es.Projection.run_once(@projection) end)

      assert log =~ "projection=es_fixture from_version=nil to_version=1"
      assert rows() == []

      assert checkpoint!() == %{
               xid: nil,
               number: nil,
               version: 1,
               target_xid: xid,
               target_number: number
             }

      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      assert rows() == [{"account", dump(account), "Счёт", false}]
    end

    test "ошибка и исключение clear/0 при подъёме version: — откат, строка чекпоинта прежняя" do
      account = Account.ID.new()
      :ok = insert_row!("account", account, "Счёт")
      :ok = insert_checkpoint!("failing_clear", 1, {100, 5})
      :ok = insert_checkpoint!("raising_clear", 1, {100, 5})

      assert {:error, %Error{code: :clear_failed}} = Es.Projection.run_once(FailingClear)

      log =
        capture_log(fn ->
          assert {:error, %Error{code: :projection_raised}} = Es.Projection.run_once(RaisingClear)
        end)

      assert log =~ "очистка сломана"

      for name <- ["failing_clear", "raising_clear"] do
        assert checkpoint!(name) == %{
                 xid: 100,
                 number: 5,
                 version: 1,
                 target_xid: nil,
                 target_number: nil
               }
      end

      assert rows() == [{"account", dump(account), "Счёт", false}]
    end

    test "версия строки чекпоинта выше version: — :outdated, события не читаются" do
      write!(@account_repo, Account.ID.new(), [open("Счёт")])
      :ok = insert_checkpoint!("es_fixture", 2)

      assert :outdated = Es.Projection.run_once(@projection)
      assert {:error, :outdated} = Es.Projection.Test.run_until_idle(@projection)

      assert rows() == []

      assert checkpoint!() == %{
               xid: nil,
               number: nil,
               version: 2,
               target_xid: nil,
               target_number: nil
             }
    end

    test "подъём version: — clear/0, чекпоинт в начало с целью и прогон истории заново до цели" do
      [first, second] = for _ <- 1..2, do: Account.ID.new()
      write!(@account_repo, first, [open("Счёт")])
      write!(@account_repo, second, [open("Второй")])

      # последнее событие хранилища — чужого типа: цель — последнее событие типов проекции
      insert_event!(Account.ID.new(), 1, "foreign.done", nil, "foreign")
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      %{xid: xid, number: number} = checkpoint!()
      TestRepo.update_all(EsFixture.Projection.Row, set: [name: "Прошлый прогон"])

      log = capture_info(fn -> assert :processed = Es.Projection.run_once(Bumped) end)

      assert log =~ "projection=es_fixture from_version=1 to_version=2"
      assert rows() == []

      assert checkpoint!() == %{
               xid: nil,
               number: nil,
               version: 2,
               target_xid: xid,
               target_number: number
             }

      assert :outdated = Es.Projection.run_once(@projection)

      log =
        capture_info(fn -> assert :processed = Es.Projection.run_once(Bumped, batch_size: 1) end)

      refute log =~ "цель пересборки достигнута"

      log =
        capture_info(fn -> assert :processed = Es.Projection.run_once(Bumped, batch_size: 1) end)

      assert log =~ "цель пересборки достигнута: projection=es_fixture version=2"

      assert :idle = Es.Projection.run_once(Bumped)
      assert %{xid: ^xid, number: ^number, version: 2} = checkpoint!()

      assert Enum.sort(rows()) ==
               Enum.sort([
                 {"account", dump(first), "Счёт", false},
                 {"account", dump(second), "Второй", false}
               ])
    end
  end

  describe "Migration.delete_checkpoint/1" do
    test "миграция потребителя удаляет строку чекпоинта своей проекции, чужие остаются" do
      :ok = insert_checkpoint!("es_fixture", 1, {100, 5})
      :ok = insert_checkpoint!("failing_clear", 2)

      # Блокировка миграций держит соединение sandbox, которого ждёт процесс миграции.
      assert :ok =
               Ecto.Migrator.up(TestRepo, @test_migration_version, DeleteCheckpoint,
                 log: false,
                 migration_lock: false
               )

      assert checkpoint!() == nil

      assert checkpoint!("failing_clear") == %{
               xid: nil,
               number: nil,
               version: 2,
               target_xid: nil,
               target_number: nil
             }
    end
  end

  describe "Test.run_until_idle/2" do
    test "запись через репозитории обоих видов → read-модель в порядке записи" do
      account = Account.ID.new()
      entity = EventFixture.AggID.new()

      write!(@account_repo, account, [open("Счёт")])
      insert_entity!(entity, "Агрегат")
      write!(@account_repo, account, [close()])
      close_entity!(entity, "Агрегат")

      assert :ok = Es.Projection.Test.run_until_idle(@projection)

      assert Enum.sort(rows()) == [
               {"account", dump(account), "Счёт", true},
               {"fixture", dump(entity), "Агрегат", true}
             ]

      assert :idle = Es.Projection.run_once(@projection)
    end

    test "список проекций по очереди; первая ошибка останавливает прогон" do
      assert {:error, %Error{code: :clear_failed}} =
               Es.Projection.Test.run_until_idle([@projection, FailingClear])

      assert checkpoint!() != nil
    end

    test "пачку держит другое соединение — {:error, :locked}" do
      assert :processed = Es.Projection.run_once(@projection)

      assert {:error, :locked} =
               in_other_connection(fn -> Es.Projection.Test.run_until_idle(@projection) end)
    end

    test "опции уходят в run_once/2: неизвестная — ArgumentError" do
      assert_raise ArgumentError, ~r/^Core\.Es\.Projection\.run_once\/2: unknown options \[:batch\]/, fn ->
        Es.Projection.Test.run_until_idle(@projection, batch: 2)
      end
    end
  end

  describe "Test.with_rebuilding/2" do
    setup do
      on_exit(fn -> :persistent_term.erase(Es.Projection.Supervisor.Mark) end)
      :ok
    end

    test "внутри блока — :projection_rebuilding сразу; после — отметка и строка на месте" do
      :ok = mark!()
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()
      write!(@account_repo, account, [close()])

      # Таймаут 30 000 мс: опрос отдал бы исход только по его истечении.
      assert {:error, %Error{kind: :app, ns: :es, code: :projection_rebuilding} = error} =
               Es.Projection.Test.with_rebuilding(@projection, fn ->
                 @projection.await(Account, account, 30_000)
               end)

      assert error.detail == %{projection: "es_fixture"}
      assert Es.Projection.Supervisor.Mark.find().await == :inline
      assert checkpoint!() == checkpoint
    end

    test "прогон после блока досчитывает события: clear/0 не зовётся" do
      :ok = mark!()
      account = Account.ID.new()
      other = EventFixture.AggID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)

      # Строка мимо проекции: старт с начала истории стёр бы её через clear/0 и не вернул.
      :ok = insert_row!("fixture", other, "Чужая")
      write!(@account_repo, account, [close()])

      assert {:error, %Error{code: :projection_rebuilding}} =
               Es.Projection.Test.with_rebuilding(@projection, fn ->
                 @projection.await(Account, account, 30_000)
               end)

      assert :ok = Es.Projection.Test.run_until_idle(@projection)

      assert Enum.sort(rows()) == [
               {"account", dump(account), "Счёт", true},
               {"fixture", dump(other), "Чужая", false}
             ]
    end

    test "исключение в блоке — отметка и строка всё равно возвращаются" do
      :ok = mark!()
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()

      assert_raise RuntimeError, "блок", fn ->
        Es.Projection.Test.with_rebuilding(@projection, fn -> raise "блок" end)
      end

      assert Es.Projection.Supervisor.Mark.find().await == :inline
      assert checkpoint!() == checkpoint
    end

    test "список проекций — неготовы все названные" do
      :ok = mark!([@projection, FailingClear])
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      write!(@account_repo, account, [close()])

      assert {{:error, %Error{code: :projection_rebuilding}}, {:error, %Error{code: :projection_rebuilding}}} =
               Es.Projection.Test.with_rebuilding([@projection, FailingClear], fn ->
                 {@projection.await(Account, account, 30_000), FailingClear.await(Account, account, 30_000)}
               end)

      assert checkpoint!() != nil
    end

    test "строки чекпоинта не было — после блока её снова нет" do
      :ok = mark!()
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert checkpoint!() == nil

      assert {:error, %Error{code: :projection_rebuilding}} =
               Es.Projection.Test.with_rebuilding(@projection, fn ->
                 @projection.await(Account, account, 30_000)
               end)

      assert checkpoint!() == nil
    end

    test "строка чекпоинта заново создана внутри блока — после блока прежняя" do
      :ok = mark!()
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      checkpoint = checkpoint!()

      assert :ok =
               Es.Projection.Test.with_rebuilding(@projection, fn ->
                 Es.Projection.Test.run_until_idle(@projection)
               end)

      assert checkpoint!() == checkpoint
    end

    test "дерево запущено — ArgumentError до снятия строки" do
      :ok = mark!()
      assert :processed = Es.Projection.run_once(@projection)
      checkpoint = checkpoint!()

      # Отметка живого дерева без самого дерева: проверка обязана сработать до снятия строки.
      :ok = Es.Projection.Supervisor.Mark.put(%{Es.Projection.Supervisor.Mark.find() | enabled: true})

      assert_raise ArgumentError, ~r/дерево запущено \(enabled: true\)/, fn ->
        Es.Projection.Test.with_rebuilding(@projection, fn -> :ok end)
      end

      assert checkpoint!() == checkpoint
    end

    test "дерево проекций не запущено — RuntimeError" do
      :persistent_term.erase(Es.Projection.Supervisor.Mark)

      assert_raise RuntimeError, ~r/дерево проекций не запущено/, fn ->
        Es.Projection.Test.with_rebuilding(@projection, fn -> :ok end)
      end
    end

    test "проекция не из projections: дерева — ArgumentError" do
      :ok = mark!([FailingClear])

      assert_raise ArgumentError, ~r/не из projections:/, fn ->
        Es.Projection.Test.with_rebuilding(@projection, fn -> :ok end)
      end
    end
  end

  describe "span" do
    setup do
      :ok = OtelFixture.attach()
      :ok
    end

    test "старт с начала — project <имя> с reset и без позиций" do
      assert :processed = Es.Projection.run_once(@projection)

      project = OtelFixture.drain() |> OtelFixture.find("project es_fixture")

      assert project.kind == :internal

      assert project.attributes == %{
               "core.es.projection.name" => "es_fixture",
               "core.es.projection.version" => 1,
               "core.es.projection.reset" => true,
               "core.es.batch.event_count" => 0
             }
    end

    test "пачка событий — корневой span с числом событий и чекпоинтом до и после" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      from = checkpoint!()
      _spans = OtelFixture.drain()

      write!(@account_repo, account, [freeze()])
      Otel.span("usecase", fn -> assert :processed = Es.Projection.run_once(@projection) end)

      spans = OtelFixture.drain()
      project = OtelFixture.find(spans, "project es_fixture")
      to = checkpoint!()

      assert project.parent_span_id == :undefined
      refute project.trace_id == OtelFixture.find(spans, "usecase").trace_id

      assert project.attributes == %{
               "core.es.projection.name" => "es_fixture",
               "core.es.projection.version" => 1,
               "core.es.projection.reset" => false,
               "core.es.batch.event_count" => 1,
               "core.es.checkpoint.from" => "#{from.xid}/#{from.number}",
               "core.es.checkpoint.to" => "#{to.xid}/#{to.number}"
             }
    end

    test "отказ на событии — core.es.event.id и статус ошибки" do
      account = Account.ID.new()
      assert :processed = Es.Projection.run_once(@projection)
      event_id = insert_event!(account, 1, "account.unknown", nil)
      _spans = OtelFixture.drain()

      assert {:error, _error} = Es.Projection.run_once(@projection)

      project = OtelFixture.drain() |> OtelFixture.find("project es_fixture")

      assert project.attributes["core.es.event.id"] == event_id
      assert project.attributes["error.type"] == "es/unknown_event_type"
      assert {:error, _message} = project.status
      refute Map.has_key?(project.attributes, "core.es.checkpoint.to")
    end

    test "холостая и заблокированная пачки span'а не дают" do
      assert :processed = Es.Projection.run_once(@projection)
      _spans = OtelFixture.drain()

      assert :idle = Es.Projection.run_once(@projection)
      assert :locked = in_other_connection(fn -> Es.Projection.run_once(@projection) end)

      assert OtelFixture.drain(50) == []
    end
  end

  # Семейство со ссылкой `codec:` мимо своего кодека: предупреждение его сверки после сборки
  # (`Core.Es.Event.Family`) остаётся в выводе компиляции, а не теста.
  defp compile_family!(name, codec) do
    namespace = inspect(Module.concat(__MODULE__, name))

    capture_io(:stderr, fn ->
      Code.compile_string(
        """
        defmodule #{namespace}.Family do
          use Core.Es.Event.Family,
            aggregate: Core.StateStoredFixture.Entity,
            aggregate_id: Core.EventFixture.AggID,
            by: Core.EventFixture.ActorID,
            codec: #{codec}

          @type t :: struct()
        end

        defmodule #{namespace}.Done do
          use Core.Es.Event,
            family: #{namespace}.Family,
            payload: nil
        end
        """,
        __ENV__.file
      )
    end)
  end

  defp expand!(opts) do
    {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Es.Projection)
    Macro.expand(quote(do: Core.Es.Projection.__using__(unquote(opts))), env)
  end

  defp compile!(name, overrides, body \\ nil) do
    opts =
      [name: "compile_test", events: [Account.Event.Opened]]
      |> Keyword.merge(overrides)
      |> Enum.reject(&match?({_, :__drop__}, &1))

    body =
      body ||
        quote do
          def project(_event), do: :ok
          def clear, do: :ok
        end

    Code.eval_quoted(
      quote do
        defmodule unquote(Module.concat(__MODULE__, name)) do
          use Core.Es.Projection,
              unquote(opts)

          unquote(body)
        end
      end
    )
  end

  # Уровень логов тестов — `:warning`: `info` пачки виден только с уровнем её модуля.
  defp capture_info(fun) do
    Logger.put_module_level(Es.Projection.Batch, :info)

    try do
      capture_log(fun)
    after
      Logger.delete_module_level(Es.Projection.Batch)
    end
  end

  # Отдельное соединение вне sandbox: блокировку пачки видит, но записанного тестом — нет.
  defp in_other_connection(fun) do
    Task.async(fn -> Sandbox.unboxed_run(TestRepo, fun) end)
    |> Task.await()
  end

  defp insert_entity!(id, name) do
    event = EventFixture.in_stream(EventFixture.created(name), id, 1)
    {:ok, _entity} = @entity_repo.insert(entity(id, 1, name, [event]), Context.new())
    :ok
  end

  defp close_entity!(id, name) do
    event = EventFixture.in_stream(EventFixture.closed(), id, 2)
    {:ok, _entity} = @entity_repo.update(entity(id, 2, name, [event]), Context.new())
    :ok
  end

  defp entity(id, version, name, events) do
    %Entity{
      id: id,
      version: Version.new!(version),
      name: name,
      children: %{},
      events: Es.Events.new(events)
    }
  end

  # Строка `es_events` в обход репозитория: тип агрегата, тег и нагрузку задаёт тест.
  defp insert_event!(account, version, tag, payload, type \\ "account") do
    event_id = dump(Es.Event.ID.new())

    row = %{
      aggregate_type: type,
      aggregate_id: dump(account),
      aggregate_version: version,
      event_id: event_id,
      tag: tag,
      payload: payload,
      by_id: dump(EsFixture.UserID.new()),
      at: DateTime.utc_now(:second)
    }

    {1, nil} = TestRepo.insert_all(Es.Store.Schema, [row])
    event_id
  end

  defp insert_row!(type, id, name) do
    row = %{aggregate_type: type, aggregate_id: dump(id), name: name, closed: false}
    {1, nil} = TestRepo.insert_all(EsFixture.Projection.Row, [row])
    :ok
  end

  defp rows do
    from(r in EsFixture.Projection.Row,
      order_by: [r.aggregate_type],
      select: {r.aggregate_type, r.aggregate_id, r.name, r.closed}
    )
    |> TestRepo.all()
  end

  defp mark!(projections \\ [@projection]) do
    :ignore =
      Es.Projection.Supervisor.start_link(
        projections: projections,
        enabled: false,
        await: :inline
      )

    :ok
  end

  defp checkpoint!(name \\ "es_fixture") do
    sql =
      "SELECT xid, number, version, target_xid, target_number FROM es_checkpoints WHERE name = $1"

    case TestRepo.query!(sql, [name]).rows do
      [] ->
        nil

      [[xid, number, version, target_xid, target_number]] ->
        %{
          xid: xid,
          number: number,
          version: version,
          target_xid: target_xid,
          target_number: target_number
        }
    end
  end

  defp insert_checkpoint!(name, version, {xid, number} \\ {nil, nil}) do
    sql = "INSERT INTO es_checkpoints (name, xid, number, version) VALUES ($1, $2, $3, $4)"
    %Postgrex.Result{num_rows: 1} = TestRepo.query!(sql, [name, xid, number, version])
    :ok
  end
end
