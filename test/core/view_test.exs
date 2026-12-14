defmodule Core.ViewTest do
  use ExUnit.Case,
    async: true

  alias Core.ViewFixture
  alias Core.ViewFixture.InCodec
  alias Core.ViewFixture.OutCodec

  defmodule IntervalPlugin do
    @moduledoc false

    use Core.Codec.Plugin,
      types: [Core.StructFixture.Interval]
  end

  defmodule IntervalView do
    @moduledoc false

    use Core.View,
      fields: [interval: [jsonb: Core.StructFixture.Interval]]
  end

  defmodule IntervalFacade do
    @moduledoc false

    use Core.Codec.Facade,
      prim: Core.CodecFixture.Prim.Internal,
      plugins: [IntervalPlugin, IntervalView.Codec]
  end

  @uuid "550e8400-e29b-41d4-a716-446655440000"
  @hex "550e8400e29b41d4a716446655440000"
  @at ~U[2024-06-01 12:00:00Z]
  @measured_at ~U[2024-06-01 12:00:00.123456Z]

  defp nested do
    ViewFixture.Nested.new(id: @uuid, name: "Вложенное")
  end

  defp view(overrides \\ []) do
    ViewFixture.Sample.new(Keyword.merge(sample_opts(), overrides))
  end

  defp sample_opts do
    [
      id: @uuid,
      name: "Образец",
      status: :new,
      version: 1,
      active: true,
      weight: Decimal.new("10.5"),
      day: ~D[2024-06-01],
      nested: nested(),
      children: [nested()],
      tags: ~w(a b),
      payload: payload(),
      marks: [%{code: "m1", at: @at, by: @uuid}],
      created_at: @at
    ]
  end

  defp dump(view, codec \\ OutCodec), do: ViewFixture.Sample.Codec.dump(view, codec)

  defp payload, do: %{"measured_at" => "2024-06-01T12:00:00.123456Z"}

  defp json_roundtrip(value), do: Jason.decode!(Jason.encode!(value))

  describe "структура" do
    test "обязательные поля в @enforce_keys, optional — нет" do
      assert %ViewFixture.Sample{id: @uuid, status: :new, weight: nil} =
               ViewFixture.Sample.new(
                 id: @uuid,
                 name: "Образец",
                 status: :new,
                 version: 1,
                 active: true,
                 children: [],
                 tags: [],
                 payload: %{},
                 marks: [],
                 created_at: @at
               )
    end

    test "пропуск обязательного поля — ошибка" do
      assert_raise KeyError, fn -> ViewFixture.Sample.new(id: @uuid) end
    end

    test "неизвестное поле — ошибка" do
      assert_raise KeyError, ~r/не объявлены в представлении/, fn ->
        ViewFixture.Sample.new(Keyword.put(sample_opts(), :nmae, "Образец"))
      end
    end

    test "состав полей структуры равен объявленному" do
      keys =
        view()
        |> Map.from_struct()
        |> Map.keys()
        |> Enum.sort()

      assert keys == Enum.sort(declared_fields())
    end

    test "общая декларация полей — IR, вид Prim без kind своего Prim" do
      assert [
               %Core.Field{name: :id, wire: "id", spec: {:prim, ViewFixture.ID}, optional?: false, personal: nil},
               %Core.Field{name: :name, spec: {:prim, ViewFixture.Name}}
               | _rest
             ] = ViewFixture.Sample.__core_fields__()

      assert length(ViewFixture.Sample.__core_fields__()) == length(declared_fields())
    end

    test "тип представления не расширяется уничтоженным значением" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Sample)

      assert {:type, {:t, _, []}} = Enum.find(types, &match?({:type, {:t, _, []}}, &1))
      refute inspect(types) =~ "Destroyed"
    end

    test "тип записи write_t равен типу чтения t" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Sample)

      assert {:type, {:write_t, {:user_type, _meta, :t, []}, []}} =
               Enum.find(types, &match?({:type, {:write_t, _, []}}, &1))
    end
  end

  describe "кодек представления" do
    test "формат полей совпадает с дампом соответствующего Prim" do
      dumped = dump(view())

      assert dumped.id == OutCodec.dump(ViewFixture.ID.new!(@uuid))
      assert dumped.created_at == OutCodec.dump(ViewFixture.CreatedAt.new!(@at))
      assert dumped.weight == OutCodec.dump(ViewFixture.Weight.new!(Decimal.new("10.5")))
      assert dumped.day == OutCodec.dump(ViewFixture.Day.new!(~D[2024-06-01]))
    end

    test "композит над приводимой базой дампится как база" do
      refs = ViewFixture.Refs.new(id: @uuid, ref: @uuid)

      for codec <- [OutCodec, InCodec] do
        dumped = ViewFixture.Refs.Codec.dump(refs, codec)

        assert dumped.ref == dumped.id
      end
    end

    test "формат зависит от профиля кодека" do
      assert dump(view(), InCodec).id == InCodec.dump(ViewFixture.ID.new!(@uuid))
      refute dump(view(), InCodec).id == dump(view()).id
    end

    test "enum, скаляры и строковые Prim уходят как есть" do
      dumped = dump(view())

      assert dumped.status == :new
      assert dumped.version == 1
      assert dumped.active == true
      assert dumped.name == "Образец"
      assert dumped.tags == ~w(a b)
    end

    test "nil в optional-полях остаётся nil" do
      dumped = dump(view(weight: nil, day: nil, nested: nil, closed_at: nil))

      assert %{weight: nil, day: nil, nested: nil, closed_at: nil} = dumped
    end

    test "вложенный View дампится своим кодеком" do
      dumped = dump(view())

      assert dumped.nested == OutCodec.dump(nested())
      assert dumped.children == [OutCodec.dump(nested())]
    end

    test "форма дампится по объявленным полям" do
      assert [%{code: "m1", at: at, by: by}] = dump(view()).marks
      assert at == OutCodec.dump(ViewFixture.CreatedAt.new!(@at))
      assert by == OutCodec.dump(ViewFixture.ID.new!(@uuid))
    end

    test "optional-поле формы отсутствует в map — берётся nil" do
      assert [%{code: "m1", by: nil}] = dump(view(marks: [%{code: "m1", at: @at}])).marks
    end

    test "форма со строковыми ключами дампится как с атомными" do
      string_keys = %{"code" => "m1", "at" => @at, "by" => @uuid}

      assert dump(view(marks: [string_keys])).marks == dump(view()).marks
    end

    test "jsonb переводится по спеке redump с точностью Prim" do
      assert %{"measured_at" => measured} = dump(view()).payload
      assert measured == OutCodec.dump(ViewFixture.MeasuredAt.new!(@measured_at))
    end

    test "не-map на месте формы уходит как есть" do
      assert dump(view(marks: ["m1"])).marks == ["m1"]
    end

    test "не-список на месте list: уходит как есть" do
      assert dump(view(tags: "a,b")).tags == "a,b"
    end

    test "jsonb-массив дампится поэлементно" do
      listy = ViewFixture.Listy.new(payloads: [payload(), payload()], marks: [])

      assert [%{"measured_at" => measured}, %{"measured_at" => same}] =
               ViewFixture.Listy.Codec.dump(listy, OutCodec).payloads

      assert measured == OutCodec.dump(ViewFixture.MeasuredAt.new!(@measured_at))
      assert same == measured
    end

    test "read-путь: jsonb типа с validate: проверку не зовёт" do
      view = %IntervalView{interval: %{"from" => 2, "to" => 1}}

      assert IntervalView.Codec.dump(view, IntervalFacade) == %{interval: %{"from" => 2, "to" => 1}}
    end

    test "jsonb: Type и list: [jsonb: Type] переводятся по выведенной спеке типа" do
      reading = %ViewFixture.Reading{
        measured_at: ViewFixture.MeasuredAt.new!(@measured_at),
        weight: ViewFixture.Weight.new!(Decimal.new("10.5")),
        status: :done
      }

      stored = json_roundtrip(InCodec.dump(reading))
      entry = %{"reading" => stored, "readings" => [stored]}
      typed = ViewFixture.Typed.new(reading: stored, readings: [stored, stored], entries: [entry])
      expected = json_roundtrip(OutCodec.dump(reading))

      assert %{
               reading: ^expected,
               readings: [^expected, ^expected],
               entries: [%{reading: ^expected, readings: [^expected]}]
             } = ViewFixture.Typed.Codec.dump(typed, OutCodec)

      assert %{reading: nil} = ViewFixture.Typed.Codec.dump(ViewFixture.Typed.new(readings: [], entries: []), OutCodec)
    end

    test "type: :map уходит как есть, nil проходит" do
      attrs = %{"a" => 1, "b" => %{"c" => ["d"]}}
      entry = %{"attrs" => attrs}
      free = ViewFixture.Free.new(attrs: attrs, extra: nil, items: [attrs, %{}], entries: [entry])

      assert %{attrs: ^attrs, extra: nil, items: [^attrs, %{}], entries: [%{attrs: ^attrs}]} =
               OutCodec.dump(free)

      assert %{extra: ^attrs} = OutCodec.dump(%{free | extra: attrs})
    end

    test "форма внутри формы дампится своим набором полей" do
      listy = ViewFixture.Listy.new(payloads: [], marks: [%{code: "m1", inner: %{at: @at}}])

      assert [%{code: "m1", inner: %{at: at}}] =
               ViewFixture.Listy.Codec.dump(listy, OutCodec).marks

      assert at == OutCodec.dump(ViewFixture.CreatedAt.new!(@at))
    end

    test "плагин остаётся dump-only" do
      assert_raise ArgumentError, fn -> OutCodec.load(ViewFixture.Sample, %{}) end
    end
  end

  describe "множество и словарь" do
    test "множество: элементы по Prim в каноническом порядке wire" do
      # Date сравнивается как терм по дню раньше года: порядок MapSet — не порядок wire.
      days = MapSet.new([~D[2024-01-02], ~D[2023-12-05]])
      assert Enum.to_list(days) == [~D[2024-01-02], ~D[2023-12-05]]

      dumped = dump_bag(bag(ids: MapSet.new([@uuid]), days: days))

      assert dumped.ids == [@hex]
      assert dumped.days == ["2023-12-05", "2024-01-02"]
    end

    test "словарь: ключ и значение по своим видам, ключ enum — строка" do
      dumped =
        dump_bag(
          bag(
            weights: %{@uuid => Decimal.new("10.5")},
            by_status: %{done: [@at]},
            notes: %{"н" => %{at: @at}}
          )
        )

      assert dumped.weights == %{@hex => "10.5"}
      assert dumped.by_status == %{"done" => [OutCodec.dump(ViewFixture.CreatedAt.new!(@at))]}
      assert dumped.notes == %{"н" => %{at: OutCodec.dump(ViewFixture.CreatedAt.new!(@at))}}
    end

    test "read-путь: jsonb-форма дампится в тот же wire, что агрегатный" do
      stock = stock()
      row = json_roundtrip(InCodec.dump(stock))

      view =
        bag(
          ids: row["ids"],
          days: row["days"],
          weights: row["weights"],
          by_status: row["by_status"],
          stock: row
        )

      expected = json_roundtrip(OutCodec.dump(stock))
      dumped = json_roundtrip(dump_bag(view))

      assert Map.take(dumped, Map.keys(expected)) == expected
      assert dumped["stock"] == expected
      assert expected["days"] == ["2023-12-05", "2024-01-02"]
    end

    test "множество Prim.Date в профиле по умолчанию: хронологический порядок у плагина, Redump и View" do
      days = [~D[2024-01-02], ~D[2023-12-05], ~D[2023-01-10]]
      chronological = [~D[2023-01-10], ~D[2023-12-05], ~D[2024-01-02]]
      assert Enum.sort(days) == days

      stock = %{stock() | days: MapSet.new(days, &ViewFixture.Day.new!/1)}
      jsonb = json_roundtrip(InCodec.dump(stock))

      assert InCodec.dump(stock)["days"] == chronological
      assert jsonb["days"] == ~w(2023-01-10 2023-12-05 2024-01-02)

      assert Core.Codec.Redump.run(
               %{jsonb | "days" => Enum.reverse(jsonb["days"])},
               {:codec, ViewFixture.Stock},
               InCodec
             )["days"] ==
               chronological

      assert ViewFixture.Bag.Codec.dump(bag(days: MapSet.new(days)), InCodec).days == chronological
    end

    test "new/1 приводит jsonb-форму к форме struct: MapSet, ключи и значения вида" do
      row = json_roundtrip(InCodec.dump(stock()))
      view = bag(ids: row["ids"], days: row["days"], weights: row["weights"], by_status: row["by_status"])

      assert view.ids == MapSet.new([@uuid])
      assert view.days == MapSet.new([~D[2023-12-05], ~D[2024-01-02]])
      assert view.weights == %{@uuid => Decimal.new("10.5")}
      assert %{done: [%DateTime{} = at], new: []} = view.by_status
      assert DateTime.compare(at, @at) == :eq
      assert bag(ids: MapSet.new([@uuid])).ids == MapSet.new([@uuid])
    end

    test "new/1: строковый ключ вне enum остаётся строкой" do
      assert bag(by_status: %{"lost" => []}).by_status == %{"lost" => []}
    end

    test "jsonb-форма множества: повторы схлопываются" do
      assert dump_bag(bag(ids: [@uuid, @uuid])).ids == [@hex]
    end

    test "nil и значение не той формы уходят как есть" do
      dumped = dump_bag(bag(ids: "x", weights: [1], days: nil, notes: nil))

      assert %{ids: "x", weights: [1], days: nil, notes: nil} = dumped
    end
  end

  describe "точность сгенерированных типов" do
    setup do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Sample)
      %{fields: struct_type_fields(types)}
    end

    test "Prim-поля типизированы по kind своего Prim", %{fields: fields} do
      assert "String.t()" = fields[:id]
      assert "DateTime.t()" = fields[:created_at]
      assert "Decimal.t() | nil" = fields[:weight]
      assert "Date.t() | nil" = fields[:day]
    end

    test "композит над приводимой базой типизирован по kind leaf-примитива" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Refs)
      fields = struct_type_fields(types)

      assert fields[:ref] == fields[:id]
      assert fields[:own_kind] == "#{fields[:id]} | nil"
    end

    test "enum, скаляры и вложенные структуры типизированы точно", %{fields: fields} do
      assert fields[:status] =~ "Status.t()"
      assert "pos_integer()" = fields[:version]
      assert "boolean()" = fields[:active]
      assert fields[:nested] =~ "Nested.t() | nil"
      assert fields[:children] =~ "[Core.ViewFixture.Nested.t()]"
      assert "[String.t()]" = fields[:tags]
      assert "map()" = fields[:payload]
      assert "[mark()]" = fields[:marks]
    end

    test "jsonb-массив и вложенная форма типизированы точно" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Listy)
      fields = struct_type_fields(types)

      assert "[map()]" = fields[:payloads]
      assert "[mark()]" = fields[:marks]
    end

    test "jsonb: Type типизирован как jsonb: {Mod, :fun}" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Typed)
      fields = struct_type_fields(types)

      assert "map() | nil" = fields[:reading]
      assert "[map()]" = fields[:readings]
    end

    test "type: :map типизирован map()" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Free)
      fields = struct_type_fields(types)

      assert "map()" = fields[:attrs]
      assert "map() | nil" = fields[:extra]
      assert "[map()]" = fields[:items]

      assert {:type, {:entry, form_type, []}} =
               Enum.find(types, &match?({:type, {:entry, _, []}}, &1))

      assert type_to_string(form_type) =~ "attrs: map()"
    end

    test "форма получает именованный тип" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Sample)

      assert {:type, {:mark, form_type, []}} =
               Enum.find(types, &match?({:type, {:mark, _, []}}, &1))

      printed = type_to_string(form_type)
      assert printed =~ "code: String.t()"
      assert printed =~ "at: DateTime.t()"
      assert printed =~ "by: String.t() | nil"
    end
  end

  describe "точность типов множества и словаря" do
    test "множество — MapSet.t(элемент), словарь — %{optional(ключ) => значение}" do
      {:ok, types} = Code.Typespec.fetch_types(ViewFixture.Bag)
      fields = struct_type_fields(types)

      assert "MapSet.t(String.t())" = fields[:ids]
      assert "MapSet.t(Date.t()) | nil" = fields[:days]
      assert "%{optional(String.t()) => Decimal.t()}" = fields[:weights]
      assert fields[:by_status] =~ ~r/^%\{optional\(.*Status.t\(\)\) => \[DateTime.t\(\)\]\}$/
      assert "%{optional(String.t()) => note()} | nil" = fields[:notes]
    end
  end

  describe "проверки декларации" do
    test "sensitive Prim не допускается" do
      assert_raise CompileError, ~r/^View: fields: secret: prim: Core\.PrimFixture\.Sensitive объявлен sensitive/, fn ->
        define(fields: [secret: [prim: Core.PrimFixture.Sensitive]])
      end
    end

    test "sensitive Prim с кастомным kind — отказ по sensitive" do
      assert_raise CompileError, ~r/SensitiveLabel объявлен sensitive/, fn ->
        define(fields: [secret: [prim: Core.PrimFixture.SensitiveLabel]])
      end
    end

    test "personal Prim допускается и показывается" do
      {{:module, mod, _, _}, _} = define(fields: [phone: [prim: Core.PrimFixture.Personal]])

      codec = Module.concat(mod, Codec)

      assert codec.dump(mod.new(phone: "+79991234567"), OutCodec) == %{phone: "+79991234567"}
    end

    test "Prim с personal и sensitive не допускается" do
      assert_raise CompileError, ~r/sensitive/, fn ->
        define(fields: [document: [prim: Core.PrimFixture.PersonalSensitive]])
      end
    end

    test "не-Enum в enum: не допускается" do
      assert_raise CompileError, ~r/^View: fields: status: enum: DateTime не Core\.Enum$/, fn ->
        define(fields: [status: [enum: DateTime]])
      end
    end

    test "не-модуль в prim: не допускается" do
      assert_raise CompileError, ~r/^View: fields: id: prim: ожидается модуль, получено "Core\.ViewFixture\.ID"$/, fn ->
        define(fields: [id: [prim: "Core.ViewFixture.ID"]])
      end
    end

    test "не-Prim в prim: не допускается" do
      assert_raise CompileError, ~r/^View: fields: id: prim: DateTime не Prim$/, fn ->
        define(fields: [id: [prim: DateTime]])
      end
    end

    test "Prim с кастомным kind не типизируется" do
      assert_raise CompileError, ~r/типизировать нечем/, fn ->
        define(fields: [id: [prim: Core.ViewTest.LabelID]])
      end
    end

    test "композит над Prim с кастомным kind не типизируется" do
      assert_raise CompileError,
                   ~r/^View: fields: ref: prim: у .*LabelRef \(leaf Core.ViewTest.LabelID\) kind :label — типизировать нечем/,
                   fn ->
                     define(fields: [ref: [prim: Core.ViewTest.LabelRef]])
                   end
    end

    test "неизвестный type:" do
      assert_raise CompileError, ~r/^View: fields: n: type: ожидается один из \[.*:map\], получено :float$/, fn ->
        define(fields: [n: [type: :float]])
      end
    end

    test "нужен ровно один kind-ключ" do
      assert_raise CompileError,
                   ~r/^View: fields: id: ожидается ровно один из .*, получено \[prim: .*, type: :string\]$/,
                   fn ->
                     define(fields: [id: [prim: Core.ViewFixture.ID, type: :string]])
                   end

      assert_raise CompileError, ~r/ровно один из/, fn ->
        define(fields: [id: [optional: true]])
      end
    end

    test "typespec: — вид вне allowlist View" do
      assert_raise CompileError, ~r/^View: fields: value: вид typespec: недопустим в хосте «View»/, fn ->
        define(quote(do: [fields: [value: [typespec: term()]]]))
      end
    end

    test "необъявленная форма" do
      assert_raise CompileError, ~r/^View: fields: items: form: форма :item не объявлена в forms:$/, fn ->
        define(fields: [items: [list: [form: :item]]])
      end
    end

    test "неиспользуемая форма" do
      assert_raise CompileError, ~r/^View: forms: формы \[:item\] объявлены, но не используются$/, fn ->
        define(
          fields: [id: [prim: Core.ViewFixture.ID]],
          forms: [item: [code: [type: :string]]]
        )
      end
    end

    test "форма, достижимая только из неиспользуемой формы, тоже неиспользуема" do
      assert_raise CompileError, ~r/\[:outer, :inner\]/, fn ->
        define(
          fields: [id: [prim: Core.ViewFixture.ID]],
          forms: [
            outer: [inner: [form: :inner]],
            inner: [code: [type: :string]]
          ]
        )
      end
    end

    test "не-View в view: не допускается" do
      assert_raise CompileError, ~r/^View: fields: nested: view: DateTime не Core\.View$/, fn ->
        define(fields: [nested: [view: DateTime]])
      end
    end

    test "jsonb требует модуль типа или ссылку на функцию-спеку" do
      assert_raise CompileError,
                   ~r/^View: fields: payload: jsonb: ожидается модуль типа или \{Модуль, :функция\} спеки redump, получено "spec"$/,
                   fn ->
                     define(fields: [payload: [jsonb: "spec"]])
                   end

      assert_raise CompileError, ~r/^View: fields: payload: jsonb: :spec недоступен/, fn ->
        define(fields: [payload: [jsonb: :spec]])
      end

      assert_raise CompileError, ~r/^View: fields: payload: jsonb: .*Specs\.missing_spec\/0 не объявлена/, fn ->
        define(fields: [payload: [jsonb: {Core.ViewFixture.Specs, :missing_spec}]])
      end
    end

    test "jsonb: Prim или Core.Enum — CompileError" do
      assert_raise CompileError,
                   ~r/^View: fields: payload: jsonb: Core\.ViewFixture\.Weight — Prim, а не тип плагина; нужен prim:$/,
                   fn ->
                     define(fields: [payload: [jsonb: Core.ViewFixture.Weight]])
                   end

      assert_raise CompileError,
                   ~r/^View: fields: payloads: jsonb: Core\.ViewFixture\.Status — Core\.Enum, а не тип плагина; нужен enum:$/,
                   fn ->
                     define(fields: [payloads: [list: [jsonb: Core.ViewFixture.Status]]])
                   end
    end

    test "forms: — keyword-список без дублей" do
      assert_raise CompileError, ~r/^View: forms: ожидается keyword-список форм, получено :mark$/, fn ->
        define(fields: [id: [prim: Core.ViewFixture.ID]], forms: :mark)
      end

      assert_raise CompileError, ~r/View: forms: повторяются \[:mark\]/, fn ->
        define(
          fields: [mark: [form: :mark]],
          forms: [mark: [code: [type: :string]], mark: [code: [type: :string]]]
        )
      end

      assert_raise CompileError, ~r/^View: forms: mark: повторяются \[:code\]$/, fn ->
        define(
          fields: [mark: [form: :mark]],
          forms: [mark: [code: [type: :string], code: [type: :boolean]]]
        )
      end
    end

    test "optional: — boolean и задаётся у самого поля" do
      assert_raise CompileError, ~r/^View: fields: id: optional: ожидается boolean, получено "да"$/, fn ->
        define(fields: [id: [prim: Core.ViewFixture.ID, optional: "да"]])
      end

      assert_raise CompileError, ~r/^View: fields: tags: list: optional: задаётся у самого поля, не в list:$/, fn ->
        define(fields: [tags: [list: [type: :string, optional: true]]])
      end
    end

    test "destroyable:, personal: и subject: — CompileError, и у элемента" do
      assert_raise CompileError, ~r/^View: fields: id: destroyable: удалён/, fn ->
        define(fields: [id: [prim: Core.ViewFixture.ID, destroyable: true]])
      end

      assert_raise CompileError, ~r/^View: fields: tags: list: destroyable: удалён/, fn ->
        define(fields: [tags: [list: [type: :string, destroyable: true]]])
      end

      assert_raise CompileError, ~r/^View: fields: id: personal: у View нет/, fn ->
        define(fields: [id: [prim: Core.ViewFixture.ID, personal: true]])
      end

      assert_raise CompileError, ~r/^View: fields: tags: list: subject: у View нет/, fn ->
        define(fields: [tags: [list: [type: :string, subject: :aggregate_id]]])
      end
    end

    test "set: и map: — форма спеки и optional: у самого поля" do
      assert_raise CompileError, ~r/^View: fields: s: set: optional: задаётся у самого поля, не в set:$/, fn ->
        define(fields: [s: [set: [type: :string, optional: true]]])
      end

      assert_raise CompileError,
                   ~r/^View: fields: m: map: ожидается \[key: спека, value: спека\], получено \[key: \[type: :string\]\]$/,
                   fn ->
                     define(fields: [m: [map: [key: [type: :string]]]])
                   end

      assert_raise CompileError,
                   ~r/^View: fields: m: map: value: optional: задаётся у самого поля, не в map: value:$/,
                   fn ->
                     define(fields: [m: [map: [key: [type: :string], value: [type: :string, optional: true]]]])
                   end
    end

    test "ключ словаря — вид с wire-строкой, не персональный" do
      assert_raise CompileError,
                   ~r/^View: fields: m: map: key: ожидается вид с wire-строкой, получено \[type: :integer\]$/,
                   fn ->
                     define(fields: [m: [map: [key: [type: :integer], value: [type: :string]]]])
                   end

      assert_raise CompileError, ~r/^View: fields: m: map: key: ожидается вид с wire-строкой/, fn ->
        define(fields: [m: [map: [key: [view: Core.ViewFixture.Nested], value: [type: :string]]]])
      end

      assert_raise CompileError, ~r/^View: fields: m: map: key: Prim .*Personal с personal: true/, fn ->
        define(fields: [m: [map: [key: [prim: Core.PrimFixture.Personal], value: [type: :string]]]])
      end
    end

    test "вложенность списков глубже допустимой" do
      assert_raise CompileError, ~r/^View: вложенность списков 4 глубже допустимой \(4\)$/, fn ->
        define(fields: [deep: [list: [list: [list: [list: [list: [type: :string]]]]]]])
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^View: неизвестные опции: \[:form\]$/, fn ->
        {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.View)
        opts = [fields: [id: [type: :string]], form: []]
        Macro.expand(quote(do: Core.View.__using__(unquote(opts))), env)
      end
    end

    test "атрибут в опции — «ожидается литерал»" do
      assert_raise CompileError, ~r/^View: fields: ожидается литерал, получено @fields$/, fn ->
        define(fields: quote(do: @fields))
      end
    end

    test "пустой и дублирующий список полей" do
      assert_raise CompileError, ~r/^View: fields: ожидается непустой keyword-список полей, получено \[\]$/, fn ->
        define(fields: [])
      end

      assert_raise CompileError, ~r/View: fields: повторяются \[:id\]/, fn ->
        define(fields: [id: [prim: Core.ViewFixture.ID], id: [type: :string]])
      end
    end
  end

  defmodule LabelID do
    use Core.Prim.UUID,
      name: "Метка",
      version: 4,
      kind: :label
  end

  defmodule LabelRef do
    use Core.Prim.Compose,
      name: "Ссылка на метку",
      of: Core.ViewTest.LabelID
  end

  # ---

  defp bag(overrides) do
    ViewFixture.Bag.new(Keyword.merge([ids: MapSet.new(), weights: %{}, by_status: %{}], overrides))
  end

  defp dump_bag(view), do: ViewFixture.Bag.Codec.dump(view, OutCodec)

  defp stock do
    %ViewFixture.Stock{
      ids: MapSet.new([ViewFixture.ID.new!(@uuid)]),
      days: MapSet.new([~D[2024-01-02], ~D[2023-12-05]], &ViewFixture.Day.new!/1),
      weights: %{ViewFixture.ID.new!(@uuid) => ViewFixture.Weight.new!(Decimal.new("10.5"))},
      by_status: %{done: [ViewFixture.CreatedAt.new!(@at)], new: []}
    }
  end

  defp declared_fields do
    ~w(id name status version active weight day nested children tags payload marks
       created_at closed_at)a
  end

  defp struct_type_fields(types) do
    {:type, {:t, {:type, _, :map, entries}, []}} =
      Enum.find(types, &match?({:type, {:t, _, []}}, &1))

    for {:type, _, :map_field_exact, [{:atom, _, key}, value]} <- entries,
        key != :__struct__,
        into: %{},
        do: {key, type_to_string(value)}
  end

  defp type_to_string(type) do
    {:"::", _, [_name, quoted]} = Code.Typespec.type_to_quoted({:printed, type, []})

    Macro.to_string(quoted)
  end

  defp define(opts) do
    Code.eval_quoted(
      quote do
        defmodule unquote(
                    Module.concat(
                      Core.ViewTest,
                      :"Generated#{System.unique_integer([:positive])}"
                    )
                  ) do
          use Core.View,
              unquote(opts)
        end
      end
    )
  end
end
