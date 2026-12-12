defmodule Core.Es.AggregateTest do
  use ExUnit.Case,
    async: true

  alias Core.Error
  alias Core.Es
  alias Core.EsFixture.Account
  alias Core.EsFixture.Account.Cmd
  alias Core.EsFixture.Account.Event
  alias Core.EsFixture.UserID
  alias Core.EventFixture
  alias Core.Version

  alias __MODULE__.DecisionProbe

  require Error

  @at Es.Event.At.new!(~U[2026-09-01 10:00:00Z])

  defmodule Tampering do
    @moduledoc "Агрегат, чей `evolve/2` пытается сам вести `id` и `version`."

    use Core.Es.Aggregate,
      event_codec: Core.EsFixture.Account.Event.Codec

    defstruct id: nil, version: nil

    @spec decide(struct(), %__MODULE__{}) :: {:ok, [module()]}

    @impl true
    def decide(_command, _state), do: {:ok, [Event.Frozen.draft()]}

    @spec evolve(%__MODULE__{}, Event.Frozen.t()) :: %__MODULE__{}

    @impl true
    def evolve(state, %Event.Frozen{}), do: %{state | id: nil, version: Version.new!(99)}
  end

  defmodule BadDecision do
    @moduledoc "Агрегат, чей `decide/2` нарушает контракт причины: возвращает не `%Error{}`."

    use Core.Es.Aggregate,
      event_codec: Core.EsFixture.Account.Event.Codec

    defstruct id: nil, version: nil

    @impl true
    def decide(_command, _state), do: {:error, :atom}

    @impl true
    def evolve(state, %Event.Frozen{}), do: state
  end

  describe "decide/2 — контракт причины" do
    test "причина не %Error{} — ArgumentError с агрегатом и командой" do
      state = struct(BadDecision, id: Account.ID.new())

      for commands <- [close(), [close()]] do
        error = assert_raise ArgumentError, fn -> BadDecision.execute(state, commands) end

        assert error.message =~ inspect(BadDecision)
        assert error.message =~ inspect(Cmd.Close)
      end
    end

    test "{:error, %Error{}} — как есть" do
      state = struct(BadDecision, id: Account.ID.new())
      error = Error.domain(BadDecision, code: :not_found, ns: :test, message: "нет")

      assert {:error, ^error} = DecisionProbe.apply_decision(BadDecision, state, close(), {:error, error})
    end

    test "{:ok, не список} — своё сообщение про форму результата" do
      state = struct(BadDecision, id: Account.ID.new())

      error =
        assert_raise ArgumentError, fn ->
          DecisionProbe.apply_decision(BadDecision, state, close(), {:ok, Event.Frozen.draft()})
        end

      assert error.message =~ "вернул {:ok, _} без списка результатов"
      assert error.message =~ inspect(BadDecision)
      assert error.message =~ inspect(Cmd.Close)
    end

    test "{:error, причина не %Error{}} — сообщение про причину" do
      state = struct(BadDecision, id: Account.ID.new())

      error =
        assert_raise ArgumentError, fn ->
          DecisionProbe.apply_decision(BadDecision, state, close(), {:error, :atom})
        end

      assert error.message =~ "вернул {:error, _} с причиной не %Core.Error{}"
      assert error.message =~ ":atom"
      assert error.message =~ inspect(BadDecision)
      assert error.message =~ inspect(Cmd.Close)
    end

    test "исход вне {:ok, список} | {:error, %Error{}} — своё сообщение" do
      state = struct(BadDecision, id: Account.ID.new())

      error = assert_raise ArgumentError, fn -> DecisionProbe.apply_decision(BadDecision, state, close(), :skip) end

      assert error.message =~ "вернул исход вне {:ok, [результаты]} | {:error, %Core.Error{}}"
      assert error.message =~ ":skip"
      assert error.message =~ inspect(BadDecision)
      assert error.message =~ inspect(Cmd.Close)
    end
  end

  describe "execute/2" do
    test "создание — событие с id, aggregate_id из состояния, версией 1, by и at из команды" do
      id = Account.ID.new()
      by = UserID.new()
      name = Account.Name.new!("Приёмка")

      assert {:ok, {[event], state}} =
               Account.execute(%Account{id: id}, %Cmd.Open{name: name, by: by, at: @at})

      assert %Event.Opened{
               id: %Es.Event.ID{},
               payload: %Event.Opened.Payload{name: ^name},
               aggregate_id: ^id,
               by: ^by,
               at: @at
             } = event

      assert event.aggregate_version == Version.new!(1)
      assert %Account{id: ^id, name: ^name, status: :open} = state
      assert state.version == Version.new!(1)
    end

    test "версии событий — по порядку от state.version, два события одной команды" do
      opened = opened()

      assert {:ok, {[%Event.Frozen{} = frozen, %Event.Closed{} = closed], state}} =
               Account.execute(opened, close())

      assert [2, 3] == Enum.map([frozen, closed], &Version.value(&1.aggregate_version))
      assert frozen.id != closed.id
      assert %Account{status: :closed} = state
      assert state.version == Version.new!(3)
    end

    test "{:ok, []} — без событий и без роста версии" do
      opened = opened()
      rename = %Cmd.Rename{name: opened.name, by: UserID.new(), at: @at}

      assert {:ok, {[], ^opened}} = Account.execute(opened, rename)
    end

    test "отказ decide/2 — как есть" do
      open = %Cmd.Open{name: Account.Name.new!("Отгрузка"), by: UserID.new(), at: @at}

      assert {:error, %Error{kind: :domain, ns: :account, code: :already_exists, detail: %{version: 1}}} =
               Account.execute(opened(), open)
    end

    test "id и version состояния ведёт библиотека, а не evolve/2" do
      id = Account.ID.new()

      assert {:ok, {[_frozen], state}} = Tampering.execute(%Tampering{id: id}, close())
      assert %Tampering{id: ^id} = state
      assert state.version == Version.new!(1)
    end
  end

  describe "execute/2 — цепочка команд" do
    test "события всех команд по порядку, версии подряд, состояние после последней" do
      opened = opened()
      name = Account.Name.new!("Отгрузка")
      rename = %Cmd.Rename{name: name, by: UserID.new(), at: @at}

      assert {:ok, {[%Event.Renamed{} = renamed, %Event.Frozen{} = frozen], state}} =
               Account.execute(opened, [rename, %Cmd.Freeze{by: UserID.new(), at: @at}])

      assert [2, 3] == Enum.map([renamed, frozen], &Version.value(&1.aggregate_version))
      assert %Account{name: ^name, status: :frozen} = state
      assert state.version == Version.new!(3)
    end

    test "отказ команды от состояния после предыдущей — отказ всей цепочки как есть" do
      rename = %Cmd.Rename{name: Account.Name.new!("Отгрузка"), by: UserID.new(), at: @at}
      freeze = %Cmd.Freeze{by: UserID.new(), at: @at}

      assert {:error, %Error{kind: :domain, code: :invalid_status, detail: %{status: :frozen}}} =
               Account.execute(opened(), [freeze, rename, close()])
    end

    test "пустая цепочка — без событий, состояние прежнее" do
      opened = opened()

      assert {:ok, {[], ^opened}} = Account.execute(opened, [])
    end

    test "вложенный список — не команда: FunctionClauseError" do
      assert_raise FunctionClauseError, fn -> Account.execute(opened(), [[close()]]) end
    end
  end

  describe "fold/2" do
    test "свёртка от любого состояния продолжает версии от state.version" do
      opened = opened()
      {:ok, {events, closed}} = Account.execute(opened, close())

      assert Account.fold(opened, events) == closed
      assert Account.fold(opened, []) == opened
    end

    test "разрыв версий — ArgumentError" do
      opened = opened()
      {:ok, {[frozen, closed], _state}} = Account.execute(opened, close())

      assert_raise ArgumentError, ~r/разрыв версий .*ожидалась 2, пришла 3/, fn ->
        Account.fold(opened, [closed])
      end

      assert_raise ArgumentError, ~r/разрыв версий .*ожидалась 1, пришла 2/, fn ->
        Account.fold(%Account{id: opened.id}, [frozen])
      end
    end

    test "чужой aggregate_id — ArgumentError" do
      {:ok, {events, _state}} = Account.execute(opened(), close())

      assert_raise ArgumentError, ~r/событие чужого агрегата/, fn ->
        Account.fold(opened(), events)
      end
    end
  end

  describe "fold/3" do
    test "результат decide/2 — события по команде, состояние после них" do
      opened = opened()
      name = Account.Name.new!("Отгрузка")
      rename = %Cmd.Rename{name: name, by: UserID.new(), at: @at}

      state = Account.fold(opened, rename, [{Event.Renamed, Event.Renamed.Payload.new(name)}])

      assert %Account{name: ^name, status: :open} = state
      assert state.version == Version.new!(2)
    end

    test "модуль события не из кодека агрегата — FunctionClauseError" do
      opened = opened()
      payload = EventFixture.Event.Created.Payload.new(EventFixture.Name.new!("Приёмка"))

      for results <- [[EventFixture.Event.Closed], [{EventFixture.Event.Created, payload}]] do
        assert_raise FunctionClauseError, fn -> Account.fold(opened, close(), results) end
      end
    end
  end

  describe "use Core.Es.Aggregate" do
    test "кодек событий — в интроспекции" do
      assert Account.__es_event_codec__() == Account.Event.Codec
    end

    test "без id или version в defstruct — CompileError" do
      for {name, fields} <- [{NoId, ~w(version name)a}, {NoVersion, ~w(id name)a}] do
        assert_raise CompileError, ~r/обязан объявить \[:id, :version\] в defstruct/, fn ->
          compile(name, [event_codec: Account.Event.Codec], fields)
        end
      end
    end

    test "состояние структурой по полям: поле без optional: true и default:, кроме id, — CompileError" do
      fields = [id: [prim: Account.ID], version: [prim: Version], name: [prim: Account.Name, optional: true]]

      assert_raise CompileError, ~r/поля состояния \[:version\] без optional: true и без default:/, fn ->
        compile(RequiredVersion, [event_codec: Account.Event.Codec], {:fields, fields})
      end
    end

    test "состояние структурой по полям: все поля, кроме id, optional: true — агрегат собирается" do
      fields = [
        id: [prim: Account.ID],
        version: [prim: Version, optional: true, default: nil],
        name: [prim: Account.Name, optional: true]
      ]

      compile(ByFields, [event_codec: Account.Event.Codec], {:fields, fields})
      aggregate = Module.concat(__MODULE__, ByFields)
      id = Account.ID.new()

      assert {:ok, {[], state}} = aggregate.execute(struct(aggregate, id: id), close())
      assert %{id: ^id, version: nil, name: nil} = state
    end

    test "состояние структурой по полям с events: — CompileError" do
      fields = [id: [prim: Account.ID], version: [prim: Version, optional: true]]

      error =
        assert_raise CompileError, fn ->
          compile(WithEvents, [event_codec: Account.Event.Codec], {:fields, fields, events: Account.Event})
        end

      assert error.description ==
               "Es.Aggregate: Core.Es.AggregateTest.WithEvents: events: у event-sourced агрегата нет — " <>
                 "состояние полем событий не владеет: события возвращает decide/2"
    end

    test "состояние структурой по полям: поле с default: без optional: — агрегат собирается, struct/2 даёт значение" do
      fields = [
        id: [prim: Account.ID],
        version: [prim: Version, optional: true],
        frozen: [type: :boolean, default: false]
      ]

      compile(WithDefault, [event_codec: Account.Event.Codec], {:fields, fields})
      aggregate = Module.concat(__MODULE__, WithDefault)
      id = Account.ID.new()

      assert %{id: ^id, version: nil, frozen: false} = struct(aggregate, id: id)
    end

    test "event_codec: не атом — CompileError" do
      assert_raise CompileError, ~r/^Es\.Aggregate: event_codec: ожидается атом, получено "account"$/, fn ->
        compile(BadCodec, [event_codec: "account"], ~w(id version)a)
      end
    end

    test "без event_codec: — CompileError" do
      assert_raise CompileError, ~r/^Es\.Aggregate: нет обязательных опций: \[:event_codec\]$/, fn ->
        compile(NoCodec, [], ~w(id version)a)
      end
    end

    test "отклоняет неизвестную опцию" do
      assert_raise CompileError, ~r/^Es\.Aggregate: неизвестные опции: \[:snapshot\]$/, fn ->
        compile(UnknownOpt, [event_codec: Account.Event.Codec, snapshot: true], ~w(id version)a)
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Es\.Aggregate: неизвестные опции: \[:evnet_codec\]$/, fn ->
        {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Es.Aggregate)
        opts = [event_codec: Account.Event.Codec, evnet_codec: Account.Event.Codec]
        Macro.expand(quote(do: Core.Es.Aggregate.__using__(unquote(opts))), env)
      end
    end

    test "атрибут в опции — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Es\.Aggregate: event_codec: ожидается литерал, получено @codec$/, fn ->
        compile(AttrCodec, [event_codec: quote(do: @codec)], ~w(id version)a)
      end
    end
  end

  # ---

  defp opened do
    open = %Cmd.Open{name: Account.Name.new!("Приёмка"), by: UserID.new(), at: @at}
    {:ok, {_events, state}} = Account.execute(%Account{id: Account.ID.new()}, open)
    state
  end

  defp close, do: %Cmd.Close{by: UserID.new(), at: @at}

  # Формы, невозможные по спеке `apply_decision/4`, передаются параметром: клоз-сайт не видит тип
  # решения, поэтому компилятор не предупреждает, а проверяется поведение точки применения решения.
  defmodule DecisionProbe do
    @moduledoc false

    @spec apply_decision(module(), struct(), struct(), term()) :: Core.Result.t({[struct()], struct()})
    def apply_decision(aggregate, state, command, decision),
      do: Core.Es.Aggregate.apply_decision(aggregate, state, command, decision)
  end

  defp compile(name, opts, fields) do
    Code.eval_quoted(
      quote do
        defmodule unquote(Module.concat(__MODULE__, name)) do
          unquote(struct_by_fields(fields))

          use Core.Es.Aggregate,
              unquote(opts)

          unquote(manual_struct(fields))

          @impl true
          def decide(_command, _state), do: {:ok, []}

          @impl true
          def evolve(state, _event), do: state
        end
      end
    )
  end

  defp struct_by_fields({:fields, fields}), do: struct_by_fields({:fields, fields, []})

  defp struct_by_fields({:fields, fields, opts}) do
    quote do
      use Core.Struct,
          unquote([fields: fields] ++ opts)
    end
  end

  defp struct_by_fields(_fields), do: nil

  defp manual_struct({:fields, _fields}), do: nil
  defp manual_struct({:fields, _fields, _opts}), do: nil
  defp manual_struct(fields), do: quote(do: defstruct(unquote(fields)))
end
