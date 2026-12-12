defmodule Core.Es.ValueChangedTest do
  use ExUnit.Case,
    async: true

  alias Core.Prim

  defmodule SampleName do
    @moduledoc false
    use Prim.String,
      name: "Имя",
      min_len: 3,
      max_len: 100
  end

  defmodule SamplePrice do
    @moduledoc false
    use Prim.Decimal,
      name: "Цена",
      min: Decimal.new("0.01"),
      scale: 2
  end

  defmodule Sample do
    @moduledoc false
    use Core.Es.ValueChanged,
      type: SampleName
  end

  defmodule SampleStatus do
    @moduledoc false
    use Core.Enum,
      name: "Статус",
      values: ~w(draft active)a
  end

  defmodule EnumSample do
    @moduledoc false
    use Core.Es.ValueChanged,
      type: SampleStatus
  end

  defmodule NilableSample do
    @moduledoc false
    use Core.Es.ValueChanged,
      type: SamplePrice,
      nilable: true
  end

  defmodule PersonalChange do
    @moduledoc false

    use Core.Es.ValueChanged,
      type: Core.PrimFixture.Personal
  end

  defmodule ChangeFamily do
    @moduledoc false

    use Core.Es.Event.Family,
      aggregate: Core.Es.Personal,
      aggregate_id: Core.EventFixture.AggID,
      by: Core.EventFixture.ActorID,
      codec: __MODULE__.Codec

    @type t :: struct()
  end

  defmodule PersonalChangeEvent do
    @moduledoc false

    use Core.Es.Event,
      family: ChangeFamily,
      payload: PersonalChange
  end

  defmodule ChangeFamily.Codec do
    @moduledoc false

    use Core.Es.Event.Codec,
      family: ChangeFamily,
      type: "value_changed_plan",
      tags: %{PersonalChangeEvent => "value_changed_plan.changed"}
  end

  test "new/2 с обязательным type" do
    old = SampleName.new!("old-name")
    new = SampleName.new!("new-name")

    assert %Sample{old_value: ^old, new_value: ^new} = Sample.new(old, new)
  end

  test "new/2 с nilable" do
    price = SamplePrice.new!("10.00")

    assert %NilableSample{old_value: nil, new_value: ^price} = NilableSample.new(nil, price)
    assert %NilableSample{old_value: ^price, new_value: nil} = NilableSample.new(price, nil)
    assert %NilableSample{old_value: nil, new_value: nil} = NilableSample.new(nil, nil)
  end

  test "new/2 с enum-типом — атом, без nil" do
    assert %EnumSample{old_value: :draft, new_value: :active} = EnumSample.new(:draft, :active)

    assert_raise FunctionClauseError, fn -> EnumSample.new(nil, :active) end
    assert_raise FunctionClauseError, fn -> EnumSample.new("draft", :active) end
  end

  test "голова new/2 закрывает тип значения" do
    assert_raise FunctionClauseError, fn -> Sample.new(SamplePrice.new!("10.00"), SampleName.new!("new-name")) end
    assert_raise FunctionClauseError, fn -> Sample.new(nil, SampleName.new!("new-name")) end
  end

  test "__core_fields__/0 — old_value и new_value по типу и nilable:" do
    assert [
             %Core.Field{name: :old_value, spec: {:prim, SampleName}, optional?: false},
             %Core.Field{name: :new_value, spec: {:prim, SampleName}, optional?: false}
           ] = Sample.__core_fields__()

    assert [
             %Core.Field{name: :old_value, spec: {:prim, SamplePrice}, optional?: true},
             %Core.Field{name: :new_value, spec: {:prim, SamplePrice}, optional?: true}
           ] = NilableSample.__core_fields__()
  end

  describe "опции use" do
    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Es.ValueChanged: неизвестные опции: \[:nilabel\]$/, fn ->
        {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Es.ValueChanged)
        Macro.expand(quote(do: Core.Es.ValueChanged.__using__(type: SampleName, nilabel: true)), env)
      end
    end

    test "атрибут в type: — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Es.ValueChanged: type: ожидается литерал, получено @type_mod$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.ValueChangedTest.AttrType do
              @type_mod Core.Es.ValueChangedTest.SampleName
              use Core.Es.ValueChanged,
                type: @type_mod
            end
          end
        )
      end
    end

    test "type: — только модуль" do
      assert_raise CompileError, ~r/^Es.ValueChanged: type: ожидается модуль, получено "x"$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.ValueChangedTest.StringType do
              use Core.Es.ValueChanged,
                type: "x"
            end
          end
        )
      end
    end

    test "nilable: — только boolean" do
      assert_raise CompileError, ~r/^Es.ValueChanged: nilable: ожидается boolean, получено :yes$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Es.ValueChangedTest.AtomNilable do
              use Core.Es.ValueChanged,
                type: Core.Es.ValueChangedTest.SampleName,
                nilable: :yes
            end
          end
        )
      end
    end
  end

  describe "интроспекция изменения" do
    test "декларация модуля, который ещё собирается, читается Core.Field.introspect/1" do
      defmodule DeclaredChange do
        @moduledoc false
        use Core.Es.ValueChanged,
          type: Core.Es.ValueChangedTest.SampleName,
          nilable: true

        @declared Core.Field.introspect(__MODULE__)

        def declared, do: @declared
      end

      assert [
               %Core.Field{name: :old_value, spec: {:prim, SampleName}, optional?: true},
               %Core.Field{name: :new_value, spec: {:prim, SampleName}, optional?: true}
             ] = DeclaredChange.declared()
    end
  end

  describe "ПДн-план" do
    test "old_value и new_value — места плана с субъектом :aggregate_id" do
      assert Core.Es.Personal.Plan.entries(PersonalChange.__core_fields__()) == [
               %{path: [:old_value], subject: :aggregate_id},
               %{path: [:new_value], subject: :aggregate_id}
             ]

      assert ChangeFamily.Codec.__es_personal__() == %{
               PersonalChangeEvent => [
                 %{path: [:old_value], subject: :aggregate_id},
                 %{path: [:new_value], subject: :aggregate_id}
               ]
             }
    end

    test "new/2 не принимает уничтоженное значение" do
      assert_raise FunctionClauseError, fn -> PersonalChange.new(%Core.Es.Personal.Destroyed{}, nil) end
    end

    test "load: {\"$pd\": null} на old_value и new_value — %Destroyed{} независимо" do
      old = Core.PrimFixture.Personal.new!("+7 900 000-00-01")
      new = Core.PrimFixture.Personal.new!("+7 900 000-00-02")

      event =
        PersonalChangeEvent.new(
          PersonalChange.new(old, new),
          Core.EventFixture.AggID.new(),
          Core.Version.new!(1),
          Core.EventFixture.ActorID.new(),
          Core.Es.Event.At.now!()
        )

      wire = ChangeFamily.Codec.dump(event, Core.CodecFixture.Internal)
      payload = Map.new(wire["payload"], fn {key, _value} -> {key, %{"$pd" => nil}} end)
      wire = %{wire | "payload" => payload}

      assert {:ok,
              %PersonalChangeEvent{
                payload: %PersonalChange{
                  old_value: %Core.Es.Personal.Destroyed{},
                  new_value: %Core.Es.Personal.Destroyed{}
                }
              }} =
               ChangeFamily.Codec.load(PersonalChangeEvent, wire, Core.CodecFixture.Internal)
    end
  end
end
