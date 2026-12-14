defmodule Core.Es.Event.PayloadTest do
  use ExUnit.Case,
    async: true

  alias Core.CodecFixture.Internal, as: InCodec
  alias Core.Error
  alias Core.EsFixture.Account
  alias Core.EsFixture.Account.Event
  alias Core.EsFixture.UserID
  alias Core.Version

  defmodule Status do
    use Core.Enum,
      name: "Статус",
      values: ~w(new done)a
  end

  defmodule Wide do
    use Core.Es.Event.Payload,
      fields: [
        name: [prim: Account.Name],
        note: [prim: Account.Name, optional: true],
        status: [enum: Status],
        tags: [list: [prim: Account.Name]],
        count: [type: :non_neg_integer, wire: "qty"]
      ]
  end

  defmodule IntervalCodec do
    @moduledoc false

    use Core.Codec.Plugin,
      types: [Core.StructFixture.Interval]
  end

  defmodule EntityFacade do
    @moduledoc false

    use Core.Codec.Facade,
      prim: Core.CodecFixture.Prim.Internal,
      plugins: [IntervalCodec]
  end

  defmodule EntityPayload do
    @moduledoc false

    use Core.Es.Event.Payload,
      fields: [interval: [entity: Core.StructFixture.Interval]]
  end

  @at ~U[2026-09-14 01:25:49Z]

  describe "use Core.Es.Event.Payload" do
    test "new/N — поля позиционно, в порядке объявления" do
      name = Account.Name.new!("Отгрузка")

      assert Wide.new(name, nil, :new, [name], 2) ==
               %Wide{name: name, note: nil, status: :new, tags: [name], count: 2}
    end

    test "голова new/N проверяет вид каждого поля" do
      name = Account.Name.new!("Отгрузка")

      assert_raise FunctionClauseError, fn -> Wide.new("Отгрузка", nil, :new, [], 2) end
      assert_raise FunctionClauseError, fn -> Wide.new(name, "у окна", :new, [], 2) end
      assert_raise FunctionClauseError, fn -> Wide.new(name, nil, "new", [], 2) end
      assert_raise FunctionClauseError, fn -> Wide.new(name, nil, :new, nil, 2) end
      assert_raise FunctionClauseError, fn -> Wide.new(name, nil, :new, [], -1) end
    end

    test "обязательны все поля, кроме optional:" do
      assert_raise ArgumentError, ~r/\[:name, :status, :tags, :count\]/, fn ->
        Code.eval_string("%Core.Es.Event.PayloadTest.Wide{}")
      end
    end

    test "default: — CompileError" do
      assert_raise CompileError,
                   ~r/^Es.Event.Payload: fields: default: у нагрузки события нет \(поля \[:name\]\)/,
                   fn ->
                     Code.eval_quoted(
                       quote do
                         defmodule Core.Es.Event.PayloadTest.Defaulted do
                           use Core.Es.Event.Payload,
                             fields: [name: [prim: Core.EsFixture.Account.Name, default: "без имени"]]
                         end
                       end
                     )
                   end
    end

    test "validate: — CompileError: событие — факт, история чинится апкастом тега или миграцией строк" do
      error =
        assert_raise CompileError, ~r/^Es\.Event\.Payload: validate: событие — факт: правило/, fn ->
          Code.eval_quoted(
            quote do
              defmodule Core.Es.Event.PayloadTest.Validated do
                use Core.Es.Event.Payload,
                  fields: [name: [prim: Core.EsFixture.Account.Name]],
                  validate: true
              end
            end
          )
        end

      assert Exception.message(error) =~ "апкастом тега или миграцией строк, а не флагом «не проверять»"
    end

    test "вложенная entity: с validate: не отвергается — её грузит свой плагин" do
      interval = %Core.StructFixture.Interval{from: 1, to: 2}

      assert EntityPayload.new(interval) == %EntityPayload{interval: interval}

      assert IntervalCodec.load(Core.StructFixture.Interval, %{"from" => 1, "to" => 2}, InCodec) ==
               {:ok, interval}
    end

    test "entity: на тип с typespec: — CompileError с именами типа и поля" do
      error =
        assert_raise CompileError, fn ->
          Code.eval_quoted(
            quote do
              defmodule Core.Es.Event.PayloadTest.TypespecEntity do
                use Core.Es.Event.Payload,
                  fields: [value: [entity: Core.StructFixture.Typed]]
              end
            end
          )
        end

      assert error.description =~
               "entity: Core.StructFixture.Typed: поле state — поле без wire: значение невыводимо"
    end

    test "destroyable: — CompileError" do
      assert_raise CompileError, ~r/^Es.Event.Payload: fields: name: destroyable: удалён/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.Event.PayloadTest.Destroyable do
              use Core.Es.Event.Payload,
                fields: [name: [prim: Core.EsFixture.Account.Name, subject: :aggregate_id, destroyable: true]]
            end
          end
        )
      end
    end

    test "ошибка спеки называет поле" do
      assert_raise CompileError, ~r/^Es.Event.Payload: fields: name: .*Status не Prim/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.Event.PayloadTest.NotPrim do
              use Core.Es.Event.Payload,
                fields: [name: [prim: Core.Es.Event.PayloadTest.Status]]
            end
          end
        )
      end
    end

    test "вид вне allowlist нагрузки — CompileError с именем хоста" do
      assert_raise CompileError,
                   ~r/^Es.Event.Payload: fields: name: вид view: недопустим в хосте «нагрузка события»/,
                   fn ->
                     Code.eval_quoted(
                       quote do
                         defmodule Core.Es.Event.PayloadTest.ViewField do
                           use Core.Es.Event.Payload,
                             fields: [name: [view: Core.ViewFixture.Nested]]
                         end
                       end
                     )
                   end
    end

    test "typespec: в нагрузке — CompileError с именем хоста" do
      assert_raise CompileError,
                   ~r/^Es.Event.Payload: fields: name: вид typespec: недопустим в хосте «нагрузка события»/,
                   fn ->
                     Code.eval_quoted(
                       quote do
                         defmodule Core.Es.Event.PayloadTest.TypespecField do
                           use Core.Es.Event.Payload,
                             fields: [name: [typespec: term()]]
                         end
                       end
                     )
                   end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError,
                   ~r/^Es.Event.Payload: нет обязательных опций: \[:fields\]; неизвестные опции: \[:field\]$/,
                   fn ->
                     {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Es.Event.Payload)
                     Macro.expand(quote(do: Core.Es.Event.Payload.__using__(field: [name: [prim: Account.Name]])), env)
                   end
    end

    test "атрибут в fields: — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Es.Event.Payload: fields: ожидается литерал, получено @fields$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.Event.PayloadTest.AttrFields do
              @fields [name: [prim: Core.EsFixture.Account.Name]]
              use Core.Es.Event.Payload,
                fields: @fields
            end
          end
        )
      end
    end

    test "в фасаде не регистрируется" do
      assert_raise ArgumentError, ~r/нет codec-плагина/, fn ->
        InCodec.load(Event.Renamed.Payload, %{"name" => "Отгрузка"})
      end
    end
  end

  describe "Event.Codec: нагрузка по полям" do
    test "dump/load через фасад — round-trip" do
      renamed = event(Event.Renamed, Event.Renamed.Payload.new(Account.Name.new!("Отгрузка")))

      assert InCodec.dump(renamed)["payload"] == %{"name" => "Отгрузка"}
      assert InCodec.load(Event.Renamed, InCodec.dump(renamed)) == {:ok, renamed}

      wire = Jason.decode!(Jason.encode!(InCodec.dump(renamed)))

      assert InCodec.load(Account.Event, wire) == {:ok, renamed}
    end

    test "вложенная entity: с validate: — загрузка через кодек события зовёт проверку" do
      codec = Core.Es.Event.PayloadTest.NestedEntityCodec
      event_mod = Module.concat(codec, Changed)
      payload_mod = EntityPayload

      {{:module, ^codec, _, _}, _binding} =
        Code.eval_quoted(
          quote do
            unquote(Core.EventFixture.family_ast(codec, Changed: payload_mod))

            defmodule unquote(codec) do
              use Core.Es.Event.Codec,
                family: unquote(Module.concat(codec, Family)),
                type: "nested_entity",
                tags: %{unquote(event_mod) => "nested_entity.changed"}
            end
          end
        )

      interval = %Core.StructFixture.Interval{from: 1, to: 2}

      event =
        event_mod.new(
          payload_mod.new(interval),
          Core.EventFixture.AggID.new(),
          Version.new!(3),
          Core.EventFixture.ActorID.new(),
          Core.Es.Event.At.new!(@at)
        )

      wire = codec.dump(event, EntityFacade)
      assert wire["payload"] == %{"interval" => %{"from" => 1, "to" => 2}}
      assert codec.load(event_mod, wire, EntityFacade) == {:ok, event}

      invalid = %{event | payload: payload_mod.new(%Core.StructFixture.Interval{from: 2, to: 1})}
      wire = codec.dump(invalid, EntityFacade)

      assert {:error, %Error{module: Core.StructFixture.Interval, ns: :struct_fixture, code: :inverted}} =
               codec.load(event_mod, wire, EntityFacade)
    end

    test "ошибка поля нагрузки — ошибка load" do
      wire = InCodec.dump(event(Event.Renamed, Event.Renamed.Payload.new(Account.Name.new!("Отгрузка"))))

      assert {:error, %Error{}} = InCodec.load(Event.Renamed, %{wire | "payload" => %{"name" => ""}})
    end

    test "кодек только с выводимыми нагрузками собирается без ручных клауз и предупреждений" do
      events = [Renamed: Event.Renamed.Payload]

      {{{:module, mod, _, _}, _}, diagnostics} =
        Code.with_diagnostics(fn ->
          Code.eval_quoted(
            quote do
              unquote(Core.EventFixture.family_ast(Core.Es.Event.PayloadTest.DerivedOnly, events))

              defmodule Core.Es.Event.PayloadTest.DerivedOnly do
                use Core.Es.Event.Codec,
                  family: Core.Es.Event.PayloadTest.DerivedOnly.Family,
                  type: "derived_only",
                  tags: %{Core.Es.Event.PayloadTest.DerivedOnly.Renamed => "derived_only.renamed"}
              end
            end
          )
        end)

      assert diagnostics == []

      renamed_mod = Core.Es.Event.PayloadTest.DerivedOnly.Renamed
      payload = Event.Renamed.Payload.new(Account.Name.new!("Отгрузка"))

      renamed =
        renamed_mod.new(
          payload,
          Core.EventFixture.AggID.new(),
          Version.new!(3),
          Core.EventFixture.ActorID.new(),
          Core.Es.Event.At.new!(@at)
        )

      assert mod.dump(renamed, InCodec)["payload"] == %{"name" => "Отгрузка"}
      assert mod.load(renamed_mod, mod.dump(renamed, InCodec), InCodec) == {:ok, renamed}
    end
  end

  describe "интроспекция нагрузки" do
    test "поля нагрузки, которая ещё собирается, читает Core.Field.introspect/1" do
      defmodule DeclaredFields do
        use Core.Es.Event.Payload,
          fields: [name: [prim: Account.Name]]

        @declared Core.Field.introspect(__MODULE__)

        def declared, do: @declared
      end

      assert [%Core.Field{name: :name, spec: {:prim, Account.Name}}] = DeclaredFields.declared()
    end
  end

  defp event(mod, payload) do
    mod.new(payload, Account.ID.new(), Version.new!(3), UserID.new(), Core.Es.Event.At.new!(@at))
  end
end
