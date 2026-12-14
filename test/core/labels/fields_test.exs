defmodule Core.Labels.FieldsTest do
  use ExUnit.Case,
    async: true

  alias Core.Labels.Fields
  alias Core.LabelsFixture.Address
  alias Core.LabelsFixture.Event.Grouped
  alias Core.LabelsFixture.Event.Linked
  alias Core.LabelsFixture.Event.NameChanged
  alias Core.LabelsFixture.Event.OriginChanged
  alias Core.LabelsFixture.Event.Reachable
  alias Core.LabelsFixture.Event.Shipped
  alias Core.LabelsFixture.Event.Tagged
  alias Core.LabelsFixture.Event.Updated
  alias Core.LabelsFixture.Name

  test "specs/1 — видимые поля в порядке спеки нагрузки" do
    assert Keyword.keys(Fields.specs(Updated.Payload)) == ~w(name count amount day moment note urgent rank)a
    assert Keyword.fetch!(Fields.specs(Updated.Payload), :name) == {:prim, Name}
  end

  test "specs/1 — спека fields: в порядке объявления, без скрытых полей" do
    assert Fields.specs(Address) == [city: {:prim, Name}, zip: {:type, :string}]
    assert Keyword.keys(Fields.specs(Tagged.Payload)) == ~w(origin tags count)a
  end

  describe "labelled?/1" do
    test "struct с решением по полям — да; struct без него, не struct и не модуль — нет" do
      assert Fields.labelled?(Address)
      assert Fields.labelled?(NameChanged.Payload)
      refute Fields.labelled?(URI)
      refute Fields.labelled?(Name)
      refute Fields.labelled?(Core.LabelsFixture.Texts)
      refute Fields.labelled?(Core.LabelsFixture.Missing)
    end
  end

  describe "visible/1" do
    test "видимые поля в порядке спеки, без скрытых" do
      assert Fields.visible(Address) == [city: {:prim, Name}, zip: {:type, :string}]
    end

    test "struct изменения — old_value / new_value со спекой значения" do
      assert Fields.visible(NameChanged.Payload) == [old_value: {:prim, Name}, new_value: {:prim, Name}]

      assert [old_value: {:text, fun}, new_value: {:text, fun}] = Fields.visible(OriginChanged.Payload)
      assert fun == (&Core.LabelsFixture.Texts.origin/1)
    end
  end

  describe "labels/1" do
    test "решение по каждому полю, у изменения — пусто" do
      assert Fields.labels(Address) == [city: "Город", zip: "Индекс", checksum: :hidden]
      assert Fields.labels(NameChanged.Payload) == []
    end
  end

  describe "paths/1" do
    test "поля типа и вложенных struct'ов в порядке объявления; элемент списка — под путём списка" do
      assert Fields.paths(Shipped.Payload) == [
               {[:address], "Адрес"},
               {[:address, :city], "Город"},
               {[:address, :zip], "Индекс"},
               {[:backup], "Запасной адрес"},
               {[:backup, :city], "Город"},
               {[:backup, :zip], "Индекс"},
               {[:lines], "Позиции"},
               {[:lines, :title], "Наименование"},
               {[:lines, :count], "Количество"},
               {[:counts], "Счётчики"},
               {[:shape], "Фигура"},
               {[:title], "Заголовок"}
             ]
    end

    test "скрытое поле путей не даёт; text: — подпись поля" do
      assert Fields.paths(Tagged.Payload) == [{[:origin], "Источник"}, {[:tags], "Метки"}, {[:count], "Количество"}]
    end

    test "map'а с id в ключах — подпись поля" do
      assert {[:limits], "Лимиты"} in Fields.paths(Linked.Payload)
    end

    test "поле-семейство — только своя подпись: варианты-Prim по типу не известны" do
      assert Fields.paths(Reachable.Payload) == [{[:contact], "Способ связи"}]
    end

    test "значение словаря struct'ов — под путём словаря; скрытый словарь путей не даёт" do
      assert Fields.paths(Grouped.Payload) == [
               {[:items], "Позиции"},
               {[:statuses], "Статусы"},
               {[:counts], "Счётчики"},
               {[:backup], "Запасные позиции"},
               {[:limits], "Лимиты"},
               {[:lines], "Строки по статусу"},
               {[:lines, :title], "Наименование"},
               {[:lines, :count], "Количество"},
               {[:days], "Дни"}
             ]
    end
  end

  describe "declare!/3 — разбор по объявлению модуля" do
    test "labels: у нагрузки — спека видимых полей из нагрузки" do
      payload = Core.Field.declare!([name: [prim: Name], note: [type: :string]], :payload, "нагрузка")

      assert Fields.declare!({:declared, payload}, {:labels, [name: "Название", note: :hidden]}, nil) == %{
               specs: [name: {:prim, Name}, note: {:type, :string}],
               fields: [name: "Название", note: :hidden],
               change: nil
             }
    end

    test "fields: у struct'а — спека видимых полей из fields:" do
      declared = Fields.declare!(:struct, {:labels, [city: "Город"]}, Fields.fields!(city: [prim: Name]))

      assert declared.specs == [city: {:prim, Name}]
      assert declared.fields == [city: "Город"]
    end

    test "спека и у нагрузки, и в fields: — CompileError" do
      payload = Core.Field.declare!([name: [prim: Name]], :payload, "нагрузка")

      assert_raise CompileError, ~r/^Labels.Fields: fields: спека поля и у декларативного типа/, fn ->
        Fields.declare!({:declared, payload}, {:labels, [name: "Название"]}, Fields.fields!(name: [prim: Name]))
      end
    end

    test "labels: без нагрузки и без fields: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: не нагрузка/, fn ->
        Fields.declare!(:struct, {:labels, [city: "Город"]}, nil)
      end
    end

    test "change: у Core.Es.ValueChanged — вид значения из его type:" do
      changed = Core.Es.ValueChanged.core_fields(Name, false)

      assert Fields.declare!({:declared, changed}, {:change, "Название"}, nil) ==
               %{specs: [], fields: [], change: {"Название", {:prim, Name}}}
    end

    test "change: у ручного struct'а с value: — вид значения из value:" do
      text = &Atom.to_string/1

      assert Fields.declare!(:struct, {:change, "Метки"}, Fields.value!(list: [text: text])).change ==
               {"Метки", {:list, {:text, text}}}
    end

    test "change: у ручного struct'а без value: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: ручной struct изменения без `value:`/, fn ->
        Fields.declare!(:struct, {:change, "Метки"}, nil)
      end
    end

    test "change: до defstruct — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: `use Core.Labels.Fields, change:` подключается после/, fn ->
        Fields.declare!(:none, {:change, "Метки"}, nil)
      end
    end
  end

  describe "опции при раскрытии" do
    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Labels.Fields: неизвестные опции: \[:lables\]$/, fn ->
        expand(lables: [city: "Город"])
      end
    end

    test "атрибут в опции-литерале — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: ожидается литерал, получено @labels$/, fn ->
        expand(quote(do: [labels: @labels]))
      end
    end

    test "выражение в fields: и value: — без отказа при раскрытии" do
      assert expand(quote(do: [labels: [city: "Город"], fields: @fields]))
      assert expand(quote(do: [change: "Метки", value: @value]))
    end

    test "value: без change: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: value: без `change:`/, fn ->
        expand(labels: [city: "Город"], value: [prim: Name])
      end
    end

    test "labels: и change: вместе — CompileError" do
      assert_raise CompileError, "Labels.Fields: ожидается одна из опций `labels:` / `change:`, получено обе", fn ->
        expand(labels: [city: "Город"], change: "Город")
      end
    end

    test "ни labels:, ни change: — CompileError" do
      assert_raise CompileError,
                   "Labels.Fields: ожидается одна из опций `labels:` / `change:`, получено ни одной",
                   fn ->
                     expand([])
                   end
    end
  end

  describe "выражение в теле" do
    test "неверное выражение в fields: — в теле, с меткой" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: ожидается непустой keyword-список, получено "city"$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.AttrFields do
              defstruct [:city]

              @fields "city"
              use Core.Labels.Fields,
                fields: @fields,
                labels: [city: "Город"]
            end
          end
        )
      end
    end

    test "неверное выражение в value: — в теле, с меткой" do
      assert_raise CompileError, ~r/^Labels.Fields: value: text: ожидается захват функции арности 1/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.AttrValue do
              defstruct [:old_value, :new_value]

              @value [text: "текст"]
              use Core.Labels.Fields,
                change: "Значение",
                value: @value
            end
          end
        )
      end
    end

    test "fields: атрибутом — собирается" do
      {{:module, module, _bytecode, _result}, _binding} =
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.AttrFieldsOk do
              defstruct [:city]

              @fields [city: [prim: Core.LabelsFixture.Name]]
              use Core.Labels.Fields,
                fields: @fields,
                labels: [city: "Город"]
            end
          end
        )

      assert Fields.specs(module) == [city: {:prim, Name}]
    end
  end

  describe "спека fields:" do
    test "у нагрузки события — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: спека поля и у декларативного типа.*\[:name\]$/, fn ->
        compile_payload(:Both,
          labels: [name: "Название", note: :hidden],
          fields: [name: [prim: Core.LabelsFixture.Name]]
        )
      end
    end

    test "видимое поле без спеки — CompileError" do
      assert_raise CompileError, ~r/NoSpec: видимые поля без спеки `fields:`: \[:zip\]/, fn ->
        compile_struct(:NoSpec, fields: [city: [prim: Core.LabelsFixture.Name]], labels: [city: "Город", zip: "Индекс"])
      end
    end

    test "спека скрытого поля — CompileError" do
      assert_raise CompileError, ~r/HiddenSpec: спека скрытых полей: \[:zip\]/, fn ->
        compile_struct(:HiddenSpec,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [type: :string]],
          labels: [city: "Город", zip: :hidden]
        )
      end
    end

    test "спека поля вне struct'а — CompileError" do
      assert_raise CompileError, ~r/ExtraSpec: спека полей вне struct'а: \[:extra\]/, fn ->
        compile_struct(:ExtraSpec,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [type: :string], extra: [type: :string]],
          labels: [city: "Город", zip: "Индекс"]
        )
      end
    end

    test "спека разбирается нормализатором плагина по полям — его отказ" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: city: Core.LabelsFixture.Count.*не Core.Enum/, fn ->
        compile_struct(:NotPrim,
          fields: [city: [enum: Core.LabelsFixture.Count], zip: [type: :string]],
          labels: [city: "Город", zip: "Индекс"]
        )
      end
    end

    test "fields: без labels: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: ожидается одна из опций `labels:` \/ `change:`/, fn ->
        compile_struct(:FieldsOnly, fields: [city: [prim: Core.LabelsFixture.Name], zip: [type: :string]])
      end
    end

    test "модуль без struct'а — CompileError" do
      assert_raise CompileError, ~r/NoStruct: не struct/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.NoStruct do
              use Core.Labels.Fields,
                fields: [city: [prim: Core.LabelsFixture.Name]],
                labels: [city: "Город"]
            end
          end
        )
      end
    end

    test "вложенный struct без Core.Labels.Fields — CompileError" do
      assert_raise CompileError, ~r/Bare: вложенный struct без `use Core.Labels.Fields`: \[:zip\]/, fn ->
        compile_struct(:Bare,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [list: [entity: URI]]],
          labels: [city: "Город", zip: "Индекс"]
        )
      end
    end

    test "struct без Core.Labels.Fields в элементе множества и значении словаря — CompileError" do
      assert_raise CompileError,
                   ~r/BareInside: вложенный struct без `use Core.Labels.Fields`: \[:city, :zip\]/,
                   fn ->
                     compile_struct(:BareInside,
                       fields: [
                         city: [set: [entity: URI]],
                         zip: [map: [key: [type: :string], value: [list: [entity: URI]]]]
                       ],
                       labels: [city: "Города", zip: "Индексы"]
                     )
                   end
    end
  end

  describe "text:" do
    test "не захват — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: zip: text: ожидается захват функции арности 1/, fn ->
        compile_struct(:NotCapture,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [text: "почтовый"]],
          labels: [city: "Город", zip: "Индекс"]
        )
      end
    end

    test "захват другой арности — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: zip: list: text: ожидается захват функции арности 1/, fn ->
        compile_struct(:Arity2,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [list: [text: &Map.get/2]]],
          labels: [city: "Город", zip: "Индекс"]
        )
      end
    end

    test "анонимная функция — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: zip: text: ожидается захват функции арности 1/, fn ->
        compile_struct(
          :Anon,
          quote(
            do: [
              fields: [city: [prim: Core.LabelsFixture.Name], zip: [text: fn zip -> zip end]],
              labels: [city: "Город", zip: "Индекс"]
            ]
          )
        )
      end
    end

    test "set: [text: …] — множество текстов функции" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_struct(:TextSet,
          fields: [city: [prim: Core.LabelsFixture.Name], zip: [set: [text: &Atom.to_string/1]]],
          labels: [city: "Город", zip: "Индексы"]
        )

      assert [city: {:prim, Name}, zip: {:set, {:text, fun}}] = Fields.specs(module)
      assert fun == (&Atom.to_string/1)
    end

    test "с другими ключами — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: zip: `text:` без других ключей/, fn ->
        compile_struct(
          :Mixed,
          quote(
            do: [
              fields: [city: [prim: Core.LabelsFixture.Name], zip: [text: &Kernel.to_string/1, optional: true]],
              labels: [city: "Город", zip: "Индекс"]
            ]
          )
        )
      end
    end
  end

  describe "отказ сборки" do
    test "поле без решения — CompileError" do
      assert_raise CompileError, ~r/Missing: поля без подписи или `:hidden`: \[:note\]/, fn ->
        compile_payload(:Missing, labels: [name: "Название"])
      end
    end

    test "подпись поля вне struct'а — CompileError" do
      assert_raise CompileError, ~r/Extra: подписи полей вне struct'а: \[:extra\]/, fn ->
        compile_payload(:Extra, labels: [name: "Название", note: :hidden, extra: "Лишнее"])
      end
    end

    test "повтор поля — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: повторяются \[:name\]$/, fn ->
        compile_payload(:Twice, labels: [name: "Название", name: "Имя", note: :hidden])
      end
    end

    test "пустая подпись — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: name: ожидается непустая строка, получено " "$/, fn ->
        compile_payload(:Blank, labels: [name: " ", note: :hidden])
      end
    end

    test "не строковая подпись — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: note: ожидается непустая строка, получено :shown$/, fn ->
        compile_payload(:NotText, labels: [name: "Название", note: :shown])
      end
    end

    test "labels: не keyword-список — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: ожидается непустой keyword-список, получено \[\]$/, fn ->
        compile_payload(:Empty, labels: [])
      end
    end

    test "без labels: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: ожидается одна из опций `labels:` \/ `change:`/, fn ->
        compile_payload(:NoLabels, [])
      end
    end

    test "подпись строкой у свободной map'ы — CompileError" do
      assert_raise CompileError, ~r/Meta: свободная map'а выходит подписями ключа и значения.*: \[:note\]/, fn ->
        compile_payload(:Meta, [labels: [name: "Название", note: "Данные"]], :map)
      end
    end

    test "видимый список map'ов — CompileError: только `:hidden`" do
      assert_raise CompileError,
                   ~r/MapList: список, множество или словарь map'ов в сведения не выходит — только `:hidden`: \[:zip\]/,
                   fn ->
                     compile_struct(:MapList,
                       fields: [city: [prim: Core.LabelsFixture.Name], zip: [list: [type: :map]]],
                       labels: [city: "Город", zip: "Индекс"]
                     )
                   end
    end

    test "map'а в элементе множества и значении словаря — CompileError: только `:hidden`" do
      assert_raise CompileError,
                   ~r/MapInside: список, множество или словарь map'ов в сведения не выходит.*: \[:city, :zip\]/,
                   fn ->
                     compile_struct(:MapInside,
                       fields: [
                         city: [set: [type: :map]],
                         zip: [map: [key: [type: :string], value: [list: [type: :map]]]]
                       ],
                       labels: [city: "Города", zip: "Индексы"]
                     )
                   end
    end

    test "скрытые множество и словарь map'ов — собираются" do
      assert {{:module, _module, _bytecode, _result}, _binding} =
               Code.eval_quoted(
                 quote do
                   defmodule Core.Labels.FieldsTest.HiddenMaps do
                     use Core.Struct,
                       fields: [
                         city: [set: [type: :map]],
                         zip: [map: [key: [type: :string], value: [type: :map]]]
                       ]

                     use Core.Labels.Fields,
                       labels: [city: :hidden, zip: :hidden]
                   end
                 end
               )
    end

    test "подписи map'ы у списка map'ов — CompileError: только `:hidden`" do
      assert_raise CompileError,
                   ~r/MapListLabels: список, множество или словарь map'ов в сведения не выходит — только `:hidden`/,
                   fn ->
                     compile_struct(:MapListLabels,
                       fields: [city: [prim: Core.LabelsFixture.Name], zip: [list: [type: :map]]],
                       labels: [city: "Город", zip: [label: "Лимиты", key: "Счёт", value: "Лимит"]]
                     )
                   end
    end

    test "подписи ключа и значения у поля, которое не map'а и не словарь — CompileError" do
      assert_raise CompileError,
                   ~r/NotMap: подписи ключа и значения `\[label:, key:, value:\]` у поля, которое не map'а и не словарь: \[:note\]/,
                   fn ->
                     compile_payload(:NotMap,
                       labels: [name: "Название", note: [label: "Данные", key: "Ключ", value: "Значение"]]
                     )
                   end
    end

    test "подписи ключа и значения у словаря внутри списка и множества — CompileError" do
      dict = [key: [type: :string], value: [prim: Core.LabelsFixture.Count]]
      labels = [label: "Лимиты", key: "Счёт", value: "Лимит"]

      assert_raise CompileError,
                   ~r/NestedDict: подписи ключа и значения .* не map'а и не словарь: \[:city, :zip\]/,
                   fn ->
                     compile_struct(:NestedDict,
                       fields: [city: [set: [map: dict]], zip: [list: [map: dict]]],
                       labels: [city: labels, zip: labels]
                     )
                   end
    end

    test "неизвестный ключ подписей map'ы — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: note: неизвестные опции: \[:hint\]$/, fn ->
        compile_payload(
          :UnknownKey,
          [labels: [name: "Название", note: [label: "Данные", key: "Ключ", value: "Значение", hint: "?"]]],
          :map
        )
      end
    end

    test "подписи map'ы без ключа — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: note: нет обязательных опций: \[:key\]$/, fn ->
        compile_payload(:NoKey, [labels: [name: "Название", note: [label: "Данные", value: "Значение"]]], :map)
      end
    end

    test "пустая подпись ключа map'ы — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: labels: note: key: ожидается непустая строка, получено ""$/, fn ->
        compile_payload(
          :BlankKey,
          [labels: [name: "Название", note: [label: "Данные", key: "", value: "Значение"]]],
          :map
        )
      end
    end

    test "use до Core.Es.Event.Payload — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: не нагрузка: `use Core.Labels.Fields` подключается после/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.Early do
              use Core.Labels.Fields,
                labels: [name: "Название"]

              use Core.Es.Event.Payload,
                fields: [name: [prim: Core.LabelsFixture.Name]]
            end
          end
        )
      end
    end

    test "struct без Core.Es.Event.Payload — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: не нагрузка: `use Core.Labels.Fields` подключается после/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.Plain do
              defstruct [:name]

              use Core.Labels.Fields,
                labels: [name: "Название"]
            end
          end
        )
      end
    end
  end

  describe "change:" do
    test "Core.Es.ValueChanged — вида значения в объявлении нет, видимых полей нет" do
      {{:module, module, _bytecode, _result}, _binding} = compile_value_changed(:Changed, change: "Название")

      assert Fields.specs(module) == []
      assert Fields.paths(module) == []
    end

    test "labels: вместе с change: — CompileError" do
      assert_raise CompileError,
                   ~r/^Labels.Fields: ожидается одна из опций `labels:` \/ `change:`, получено обе$/,
                   fn ->
                     compile_value_changed(:Both, change: "Название", labels: [old_value: "Было", new_value: "Стало"])
                   end
    end

    test "value: у типа с декларацией изменения — CompileError" do
      assert_raise CompileError,
                   ~r/^Labels.Fields: `value:` у типа с декларацией изменения — вид значения задаёт декларация/,
                   fn ->
                     compile_value_changed(:Typed, change: "Название", value: [prim: Core.LabelsFixture.Name])
                   end
    end

    test "fields: вместе с change: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: fields: вместе с `change:`/, fn ->
        compile_value_changed(:WithFields, change: "Название", fields: [old_value: [prim: Core.LabelsFixture.Name]])
      end
    end

    test "пустая подпись изменения — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: change: ожидается непустая строка, получено ""$/, fn ->
        compile_value_changed(:BlankChange, change: "")
      end
    end

    test "use выше Core.Es.ValueChanged — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: `use Core.Labels.Fields, change:` подключается после/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.Late do
              use Core.Labels.Fields,
                change: "Название",
                value: [prim: Core.LabelsFixture.Name]

              use Core.Es.ValueChanged,
                type: Core.LabelsFixture.Name
            end
          end
        )
      end
    end

    test "ручной struct изменения без value: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: ручной struct изменения без `value:`/, fn ->
        compile_change(:NoValue, [:old_value, :new_value], change: "Значение")
      end
    end

    test "value: без change: — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: value: без `change:`/, fn ->
        compile_change(:Orphan, [:old_value, :new_value],
          labels: [old_value: "Было", new_value: "Стало"],
          value: [type: :string]
        )
      end
    end

    test "struct без old_value / new_value — CompileError" do
      assert_raise CompileError, ~r/Current: struct изменения без полей: \[:new_value\]/, fn ->
        compile_change(:Current, [:old_value, :current], change: "Значение", value: [type: :string])
      end
    end

    test "лишнее поле struct'а изменения — CompileError" do
      assert_raise CompileError,
                   ~r/Reason: поля struct'а изменения вне `old_value` \/ `new_value`: \[:reason\]/,
                   fn ->
                     compile_change(:Reason, [:old_value, :new_value, :reason],
                       change: "Значение",
                       value: [type: :string]
                     )
                   end
    end

    test "value: разбирается нормализатором плагина по полям — его отказ" do
      assert_raise CompileError, ~r/^Labels.Fields: value: Core.LabelsFixture.Count не Core.Enum$/, fn ->
        compile_change(:NotEnum, [:old_value, :new_value], change: "Значение", value: [enum: Core.LabelsFixture.Count])
      end
    end

    test "value: text: не захватом — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: value: text: ожидается захват функции арности 1/, fn ->
        compile_change(:NotCaptureValue, [:old_value, :new_value], change: "Значение", value: [text: "текст"])
      end
    end

    test "вложенный struct без Core.Labels.Fields — CompileError" do
      assert_raise CompileError,
                   ~r/BareValue: вложенный struct без `use Core.Labels.Fields`: \[:old_value, :new_value\]/,
                   fn ->
                     compile_change(:BareValue, [:old_value, :new_value], change: "Значение", value: [entity: URI])
                   end
    end

    test "значение-map'а и список map'ов на любой глубине — CompileError без советов" do
      values = [
        MapValue: [type: :map],
        MapListValue: [list: [type: :map]],
        MapListsValue: [list: [list: [type: :map]]],
        MapSetValue: [set: [type: :map]],
        MapDictValue: [map: [key: [type: :string], value: [list: [type: :map]]]]
      ]

      for {name, value} <- values do
        error =
          assert_raise CompileError, fn ->
            compile_change(name, [:old_value, :new_value], change: "Значение", value: value)
          end

        assert error.description =~
                 "#{name}: значение изменения — map'а или список, множество или словарь map'ов: " <>
                   "в сведения не выходит, подписать его нельзя"

        refute error.description =~ ":hidden"
        refute error.description =~ "[label:, key:, value:]"
      end
    end
  end

  describe "вид поля вне allowlist подписей" do
    test "view:, form:, jsonb: у декларативного хоста — CompileError: хост, поле и вид" do
      mark = [mark: [at: [type: :string]]]

      cases = [
        {:ViewKind, :view, [view: Core.ViewFixture.Nested], []},
        {:FormKind, :form, [form: :mark], mark},
        {:JsonbKind, :jsonb, [jsonb: {Core.ViewFixture.Specs, :payload_spec}], []}
      ]

      for {name, kind, spec, forms} <- cases do
        message = "Labels.Fields Core.Labels.FieldsTest.#{name}: поле shown: вид #{kind}: недопустим в хосте «подписи»"

        assert_raise CompileError, ~r/#{Regex.escape(message)}/, fn ->
          compile_labels_view(name, [shown: spec], [labels: [shown: "Показано"]], forms)
        end
      end
    end

    test "вложенный вид вне allowlist — CompileError с полем, где вид объявлен" do
      spec = [list: [jsonb: {Core.ViewFixture.Specs, :payload_spec}]]

      assert_raise CompileError,
                   ~r/Labels\.Fields Core\.Labels\.FieldsTest\.LabelsNested: поле shown: вид jsonb: недопустим/,
                   fn -> compile_labels_view(:LabelsNested, [shown: spec], labels: [shown: "Показано"]) end
    end

    test "скрытое поле с видом вне allowlist сборку не ломает" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_labels_view(
          :LabelsHidden,
          [shown: [view: Core.ViewFixture.Nested], other: [type: :string]],
          labels: [shown: :hidden, other: "Прочее"]
        )

      assert Fields.specs(module) == [other: {:type, :string}]
    end

    test "View с полями общих видов подписи подписывается законно" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_labels_view(
          :LabelsViewCommon,
          [shown: [prim: Core.LabelsFixture.Name], other: [type: :string]],
          labels: [shown: "Показано", other: "Прочее"]
        )

      assert Fields.specs(module) == [shown: {:prim, Core.LabelsFixture.Name}, other: {:type, :string}]
      assert Fields.paths(module) == [{[:shown], "Показано"}, {[:other], "Прочее"}]
    end

    test "ручной путь fields: даёт тот же отказ" do
      assert_raise CompileError,
                   ~r/^Labels.Fields: fields: zip: вид view: недопустим в хосте «подписи»/,
                   fn ->
                     compile_struct(:ManualView,
                       fields: [city: [prim: Core.LabelsFixture.Name], zip: [view: Core.ViewFixture.Nested]],
                       labels: [city: "Город", zip: "Индекс"]
                     )
                   end
    end
  end

  test "map'а с подписями ключа и значения собирается; спека — map" do
    {{:module, module, _bytecode, _result}, _binding} =
      compile_payload(
        :LabelledMap,
        [labels: [name: "Название", note: [value: "Лимит", key: "Счёт", label: "Лимиты"]]],
        :map
      )

    assert Fields.specs(module) == [name: {:prim, Name}, note: {:type, :map}]
    assert Fields.paths(module) == [{[:name], "Название"}, {[:note], "Лимиты"}]
  end

  test "словарь с подписями ключа и значения собирается; подпись строкой — тоже" do
    {{:module, module, _bytecode, _result}, _binding} =
      compile_struct(:LabelledDict,
        fields: [
          city: [map: [key: [type: :string], value: [prim: Core.LabelsFixture.Count]]],
          zip: [map: [key: [type: :string], value: [prim: Core.LabelsFixture.Count]]]
        ],
        labels: [city: [label: "Лимиты", key: "Счёт", value: "Лимит"], zip: "Запасные лимиты"]
      )

    assert Fields.labels(module) == [city: [label: "Лимиты", key: "Счёт", value: "Лимит"], zip: "Запасные лимиты"]
    assert Fields.paths(module) == [{[:city], "Лимиты"}, {[:zip], "Запасные лимиты"}]
  end

  describe "typespec: в подписях" do
    test "видимое поле — CompileError с подсказкой :hidden" do
      assert_raise CompileError,
                   ~r/Labels\.Fields Core\.Labels\.FieldsTest\.ShownTypespec: поле value: .*:hidden/,
                   fn ->
                     compile_typespec_struct(
                       :ShownTypespec,
                       [value: [typespec: quote(do: atom())]],
                       labels: [value: "Значение"]
                     )
                   end
    end

    test "скрытое поле собирается и в specs/1 не попадает" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_typespec_struct(
          :HiddenTypespec,
          [value: [typespec: quote(do: atom())], name: [type: :string]],
          labels: [value: :hidden, name: "Имя"]
        )

      assert Fields.labels(module) == [value: :hidden, name: "Имя"]
      assert Fields.specs(module) == [name: {:type, :string}]
      assert Fields.visible(module) == [name: {:type, :string}]
      assert Fields.paths(module) == [{[:name], "Имя"}]
    end
  end

  describe "структура по полям" do
    test "labels: без fields: — вид полей из спеки структуры, без скрытых" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_core_struct(:Parcel, labels: [name: "Название", note: "Примечание", trace: :hidden])

      assert Fields.specs(module) == [name: {:prim, Name}, note: {:type, :string}]
      assert Fields.paths(module) == [{[:name], "Название"}, {[:note], "Примечание"}]
    end

    test "events: — поле событий подписи не видят, решение о нём не нужно" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_events_struct(:Journal, labels: [name: "Название", note: "Примечание", trace: :hidden])

      assert Fields.labels(module) == [name: "Название", note: "Примечание", trace: :hidden]
      assert Fields.specs(module) == [name: {:prim, Name}, note: {:type, :string}]
    end

    test "events: и подпись поля events — CompileError" do
      for {name, label} <- [HiddenEvents: :hidden, ShownEvents: "События"] do
        assert_raise CompileError,
                     ~r/#{name}: подпись поля событий — его порождает `use Core.Struct, events:`.*: \[:events\]$/,
                     fn ->
                       compile_events_struct(name,
                         labels: [name: "Название", note: "Примечание", trace: :hidden, events: label]
                       )
                     end
      end
    end

    test "fields: рядом со структурой — CompileError" do
      assert_raise CompileError,
                   ~r/^Labels.Fields: fields: спека поля и у декларативного типа.*\[:name\]$/,
                   fn ->
                     compile_core_struct(:Twice,
                       fields: [name: [prim: Core.LabelsFixture.Name]],
                       labels: [name: "Название", note: "Примечание", trace: :hidden]
                     )
                   end
    end

    test "поле без решения — CompileError, как у ручного struct'а" do
      assert_raise CompileError, ~r/Undecided: поля без подписи или `:hidden`: \[:trace\]/, fn ->
        compile_core_struct(:Undecided, labels: [name: "Название", note: "Примечание"])
      end
    end

    test "подпись поля вне структуры — CompileError" do
      assert_raise CompileError, ~r/Outside: подписи полей вне struct'а: \[:extra\]/, fn ->
        compile_core_struct(:Outside, labels: [name: "Название", note: "Примечание", trace: :hidden, extra: "Лишнее"])
      end
    end

    test "вложенный struct без Core.Labels.Fields — CompileError" do
      assert_raise CompileError, ~r/BareEntity: вложенный struct без `use Core.Labels.Fields`: \[:uri\]/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.BareEntity do
              use Core.Struct,
                fields: [uri: [entity: URI]]

              use Core.Labels.Fields,
                labels: [uri: "Адрес"]
            end
          end
        )
      end
    end

    test "change: — вид значения из спеки old_value / new_value" do
      {{:module, module, _bytecode, _result}, _binding} =
        compile_core_change(:StructChanged, [old_value: [prim: Name, optional: true], new_value: [prim: Name]],
          change: "Название"
        )

      assert Fields.change(module) == {"Название", {:prim, Name}}
      assert Fields.visible(module) == [old_value: {:prim, Name}, new_value: {:prim, Name}]
    end

    test "change: и value: — CompileError" do
      assert_raise CompileError,
                   ~r/^Labels.Fields: `value:` у типа с декларацией изменения — вид значения задаёт декларация/,
                   fn ->
                     compile_core_change(:ChangedValue, [old_value: [prim: Name], new_value: [prim: Name]],
                       change: "Название",
                       value: [prim: Core.LabelsFixture.Count]
                     )
                   end
    end

    test "change: и разный вид old_value / new_value — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: структура изменения: ожидается один вид у/, fn ->
        compile_core_change(:ChangedKinds, [old_value: [prim: Name], new_value: [type: :string]], change: "Название")
      end
    end

    test "change: и поле вне old_value / new_value — CompileError, как у ручного struct'а" do
      assert_raise CompileError, ~r/ChangedReason: поля struct'а изменения вне `old_value` \/ `new_value`/, fn ->
        compile_core_change(
          :ChangedReason,
          [old_value: [prim: Name], new_value: [prim: Name], reason: [type: :string]],
          change: "Название"
        )
      end
    end

    test "use до Core.Struct — CompileError" do
      assert_raise CompileError, ~r/^Labels.Fields: не нагрузка: .*`use Core.Struct`/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.FieldsTest.EarlyStruct do
              use Core.Labels.Fields,
                labels: [name: "Название"]

              use Core.Struct,
                fields: [name: [prim: Core.LabelsFixture.Name]]
            end
          end
        )
      end
    end
  end

  test "свободная map под :hidden собирается" do
    {{:module, module, _bytecode, _result}, _binding} =
      compile_payload(:HiddenMap, [labels: [name: "Название", note: :hidden]], :map)

    assert Fields.specs(module) == [name: {:prim, Name}]
  end

  test "использование модуля — вопрос интроспекции, а не роли хоста" do
    module = Core.LabelsFixture.PersonalPlace

    assert Fields.specs(module) == [name: {:prim, Name}, phones: {:list, {:prim, Core.PrimFixture.Personal}}]
    assert Fields.paths(module) == [{[:name], "Имя"}, {[:phones], "Телефоны"}]
  end

  test "ручной struct: fields: разбирается общим конструктором, personal: допустим" do
    {{:module, module, _bytecode, _result}, _binding} =
      compile_struct(:PersonalFields,
        fields: [city: [prim: Name, personal: true], zip: [type: :string]],
        labels: [city: "Город", zip: "Индекс"]
      )

    assert Fields.specs(module) == [city: {:prim, Name}, zip: {:type, :string}]
  end

  # ---

  defp expand(opts) do
    {:ok, env} = Macro.Env.define_require(__ENV__, [], Fields)
    Macro.expand(quote(do: Core.Labels.Fields.__using__(unquote(opts))), env)
  end

  defp compile_struct(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          defstruct [:city, :zip]

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_labels_view(name, fields, opts, forms \\ []) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.View,
            fields: unquote(fields),
            forms: unquote(forms)

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_value_changed(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Es.ValueChanged,
            type: Core.LabelsFixture.Name

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_change(name, fields, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          defstruct unquote(fields)

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_typespec_struct(name, fields, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Struct,
            fields: unquote(fields)

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_core_struct(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Struct,
            fields: [
              name: [prim: Core.LabelsFixture.Name],
              note: [type: :string, optional: true],
              trace: [type: :string]
            ]

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_events_struct(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Struct,
            fields: [
              name: [prim: Core.LabelsFixture.Name],
              note: [type: :string, optional: true],
              trace: [type: :string]
            ],
            events: Core.EventFixture.Event

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_core_change(name, fields, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Struct,
            fields: unquote(fields)

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end

  defp compile_payload(name, opts, note_type \\ :string) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Es.Event.Payload,
            fields: [
              name: [prim: Core.LabelsFixture.Name],
              note: [type: unquote(note_type), personal: false, optional: true]
            ]

          use Core.Labels.Fields,
              unquote(opts)
        end
      end
    )
  end
end
