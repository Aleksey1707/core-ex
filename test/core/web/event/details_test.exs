defmodule Core.Web.Event.DetailsTest do
  use ExUnit.Case,
    async: true

  import OpenApiSpex.TestAssertions

  alias Core.CodecFixture.External
  alias Core.Es.Event.At
  alias Core.Es.Personal
  alias Core.EsFixture.Itinerary
  alias Core.EsFixture.Itinerary.Event.Planned
  alias Core.EventFixture.AggID
  alias Core.LabelsFixture.Address
  alias Core.LabelsFixture.Amount
  alias Core.LabelsFixture.AuthorID
  alias Core.LabelsFixture.BaseUnit
  alias Core.LabelsFixture.Count
  alias Core.LabelsFixture.Day
  alias Core.LabelsFixture.Event
  alias Core.LabelsFixture.Holder
  alias Core.LabelsFixture.ItemID
  alias Core.LabelsFixture.Line
  alias Core.LabelsFixture.Moment
  alias Core.LabelsFixture.Name
  alias Core.LabelsFixture.Shape
  alias Core.LabelsFixture.SnapshotID
  alias Core.LabelsFixture.Title
  alias Core.LabelsFixture.Unit
  alias Core.LabelsFixture.UserID
  alias Core.LabelsFixture.WebEvent
  alias Core.Version
  alias Core.WebEventFixture.UserRef
  alias OpenApiSpex.Components
  alias OpenApiSpex.Info
  alias OpenApiSpex.OpenApi

  describe "нагрузка по полям" do
    test "вид строкой, число строкой с десятичной точкой, дата и дата-время дампом кодека, «Да»" do
      moment = Moment.new!(~U[2026-10-13 09:30:00.000000Z])

      payload =
        Event.Updated.Payload.new(
          Name.new!("Склад"),
          Count.new!(3),
          Amount.new!("12.50"),
          Day.new!(~D[2026-10-13]),
          moment,
          "первая партия",
          true,
          2,
          "импорт"
        )

      assert wire(event(Event.Updated, payload), %{}) == %{
               "title" => "Запись изменена",
               "details" => [
                 text("Название", "Склад"),
                 number("Количество", "3"),
                 number("Сумма", "12.50"),
                 detail("День", "date", "2026-10-13"),
                 detail("Момент", "datetime", External.dump(moment)),
                 text("Примечание", "первая партия"),
                 text("Срочно", "Да"),
                 number("Ранг", "2")
               ]
             }
    end

    test "поле без значения — value: null со своим видом; «Нет»" do
      payload =
        Event.Updated.Payload.new(
          Name.new!("Склад"),
          Count.new!(0),
          nil,
          Day.new!(~D[2026-10-13]),
          Moment.new!(~U[2026-10-13 09:30:00.000000Z]),
          nil,
          false,
          1,
          "импорт"
        )

      %{"details" => details} = wire(event(Event.Updated, payload), %{})

      assert number("Сумма", nil) in details
      assert text("Примечание", nil) in details
      assert text("Срочно", "Нет") in details
    end
  end

  test "decimal кодека — нормальная запись строкой" do
    {{:module, web_event, _bytecode, _exports}, []} =
      compile_event(:DecimalProfile,
        codec: Core.CodecFixture.Internal,
        user_ref: [dump: &WebEvent.user_ref/2, schema: UserRef],
        labels: true
      )

    payload =
      Event.Updated.Payload.new(
        Name.new!("Склад"),
        Count.new!(3),
        Amount.new!("1E+3"),
        day(),
        moment(),
        nil,
        true,
        1,
        "импорт"
      )

    %Event.Updated{by: by} = event = event(Event.Updated, payload)

    assert %{details: [_name, _count, %{label: "Сумма", kind: "number", value: "1000"} | _]} =
             web_event.to_wire(event, %{by => "Автор"})
  end

  test "float в значении map'ы — нормальная запись строкой, без экспоненты" do
    item = ItemID.new()
    [owner, author] = for _ <- 1..2, do: UserID.new()

    payload =
      Event.Linked.Payload.new(
        item,
        nil,
        [],
        owner,
        AuthorID.new!(author),
        SnapshotID.new(),
        Unit.new!("kg"),
        BaseUnit.new!("kg"),
        %{"большое" => 1.0e20, "дробное" => 2.5, "малое" => 1.0e-7}
      )

    refs = %{item => "Позиция 1", owner => "Владелец", author => "Автор"}

    assert %{"details" => [_ | _] = details} = wire(event(Event.Linked, payload), refs)

    assert List.last(details) ==
             list("Лимиты", [
               %{"kind" => "group", "value" => [text("Позиция", "большое"), number("Лимит", "100000000000000000000")]},
               %{"kind" => "group", "value" => [text("Позиция", "дробное"), number("Лимит", "2.5")]},
               %{"kind" => "group", "value" => [text("Позиция", "малое"), number("Лимит", "0.0000001")]}
             ])
  end

  test "title и details — рядом с полями события, автор — ссылкой на учётную запись" do
    %Event.Closed{by: by} = closed = event(Event.Closed, nil)

    assert %{type: "labels.closed", by: %{login: "Автор"}, title: "Запись закрыта", details: []} =
             WebEvent.to_wire(closed, %{by => "Автор"})
  end

  test "вложенность: группа, список групп и чисел без подписи, вариант семейства, композит" do
    payload =
      Event.Shipped.Payload.new(
        %Address{city: Name.new!("Казань"), zip: "420000", checksum: "x1"},
        nil,
        [%Line{title: Name.new!("Болт"), count: Count.new!(4)}],
        [Count.new!(4)],
        %Shape.Rect{width: 2, height: 5},
        Title.new!("Срочная отправка")
      )

    assert wire(event(Event.Shipped, payload), %{}) == %{
             "title" => "Заказ отправлен",
             "details" => [
               group("Адрес", [text("Город", "Казань"), text("Индекс", "420000")]),
               group("Запасной адрес", nil),
               list("Позиции", [
                 %{"kind" => "group", "value" => [text("Наименование", "Болт"), number("Количество", "4")]}
               ]),
               list("Счётчики", [%{"kind" => "number", "value" => "4"}]),
               group("Фигура", [number("Ширина", "2"), number("Высота", "5")]),
               text("Заголовок", "Срочная отправка")
             ]
           }
  end

  describe "ссылки" do
    test "ref — {entity, id, name} с видом записи в camelCase, user — дамп user_ref:, id — текстом" do
      [item, other] = for _ <- 1..2, do: ItemID.new()
      [owner, author] = for _ <- 1..2, do: UserID.new()
      snapshot = SnapshotID.new()

      payload =
        Event.Linked.Payload.new(
          item,
          nil,
          [other],
          owner,
          AuthorID.new!(author),
          snapshot,
          Unit.new!("kg"),
          BaseUnit.new!("pc"),
          nil
        )

      refs = %{item => "Позиция 1", other => nil, owner => "Владелец", author => "Автор"}

      assert wire(event(Event.Linked, payload), refs) == %{
               "title" => "Позиция связана",
               "details" => [
                 ref("Позиция", item, "Позиция 1"),
                 detail("Запасная позиция", "ref", nil),
                 list("Позиции", [%{"kind" => "ref", "value" => ref_value(other, nil)}]),
                 user("Владелец", owner, "Владелец"),
                 user("Автор", author, "Автор"),
                 text("Снимок", External.dump(snapshot)),
                 text("Единица", "Килограмм"),
                 text("Базовая единица", "Штука"),
                 list("Лимиты", nil)
               ]
             }
    end

    test "map'а с id в ключах — список групп «ключ — значение»" do
      keyed = ItemID.new()
      payload = %Event.Limited.Payload{limits: %{keyed => Count.new!(5)}}

      assert wire(event(Event.Limited, payload), %{keyed => "Позиция 5"}) == %{
               "title" => "Лимиты заданы",
               "details" => [
                 list("Лимиты", [
                   %{"kind" => "group", "value" => [ref("Позиция", keyed, "Позиция 5"), number("Лимит", "5")]}
                 ])
               ]
             }
    end

    test "множество — элементы без подписи, словарь — пары key / value, с подписями сторон у подписанного" do
      [first, second] = Enum.sort([ItemID.new(), ItemID.new()], &(ItemID.value(&1) <= ItemID.value(&2)))
      keyed = ItemID.new()
      refs = %{first => "Позиция 1", second => "Позиция 2", keyed => "Позиция 3"}

      payload =
        Event.Grouped.Payload.new(
          MapSet.new([second, first]),
          MapSet.new([:active]),
          MapSet.new(),
          nil,
          %{keyed => Count.new!(5)},
          %{active: %Line{title: Name.new!("Болт"), count: Count.new!(2)}},
          %{},
          nil
        )

      item = fn id -> %{"kind" => "ref", "value" => ref_value(id, refs[id])} end

      assert wire(event(Event.Grouped, payload), refs) == %{
               "title" => "Позиции сгруппированы",
               "details" => [
                 detail("Позиции", "set", [item.(first), item.(second)]),
                 detail("Статусы", "set", [%{"kind" => "text", "value" => "Активна"}]),
                 detail("Счётчики", "set", []),
                 detail("Запасные позиции", "set", nil),
                 detail("Лимиты", "map", [
                   %{"key" => Map.put(item.(keyed), "label", "Позиция"), "value" => number("Лимит", "5")}
                 ]),
                 detail("Строки по статусу", "map", [
                   %{
                     "key" => %{"kind" => "text", "value" => "Активна"},
                     "value" => %{
                       "kind" => "group",
                       "value" => [text("Наименование", "Болт"), number("Количество", "2")]
                     }
                   }
                 ]),
                 detail("Дни", "set", nil)
               ]
             }
    end

    test "id, которого нет в словаре ссылок, — ArgumentError" do
      payload =
        Event.Linked.Payload.new(
          ItemID.new(),
          nil,
          [],
          UserID.new(),
          AuthorID.new!(UserID.new()),
          SnapshotID.new(),
          Unit.new!("kg"),
          BaseUnit.new!("kg"),
          nil
        )

      %Event.Linked{by: by} = event = event(Event.Linked, payload)

      assert_raise ArgumentError, ~r/нет в словаре ссылок/, fn ->
        WebEvent.to_wire(event, %{by => "Автор"})
      end
    end
  end

  describe "изменение" do
    test "{label, kind: change, old, new}, стороны без подписи" do
      payload = Event.NameChanged.Payload.new(Name.new!("Склад"), Name.new!("Склад у реки"))

      assert wire(event(Event.NameChanged, payload), %{}) == %{
               "title" => "Название изменено",
               "details" => [
                 %{
                   "label" => "Название",
                   "kind" => "change",
                   "old" => %{"kind" => "text", "value" => "Склад"},
                   "new" => %{"kind" => "text", "value" => "Склад у реки"}
                 }
               ]
             }
    end

    test "сторона без значения — value: null" do
      payload = Event.StatusSwitched.Payload.new(nil, :active)

      assert %{"details" => [%{"old" => %{"kind" => "text", "value" => nil}, "new" => %{"value" => "Активна"}}]} =
               wire(event(Event.StatusSwitched, payload), %{})
    end
  end

  test "нагрузка-Prim — одно сведение, нагрузка nil — пустые сведения" do
    assert wire(event(Event.Renamed, Name.new!("Склад")), %{}) == %{
             "title" => "Запись переименована",
             "details" => [text("Название", "Склад")]
           }

    assert wire(event(Event.Closed, nil), %{}) == %{"title" => "Запись закрыта", "details" => []}
  end

  describe "ПДн-значение" do
    test "живое — сведением своего вида" do
      owner = UserID.new()

      assert wire(contacted(owner), %{owner => "Владелец"}) == %{
               "title" => "Контакт указан",
               "details" => [
                 text("Владелец", "Анна"),
                 group("Адрес", [text("Город", "Казань"), text("Индекс", nil)]),
                 list("Псевдонимы", [%{"kind" => "text", "value" => "Аня"}]),
                 user("Учётная запись", owner, "Владелец"),
                 list("Лимиты", [%{"kind" => "group", "value" => [text("Позиция", "склад"), number("Лимит", "5")]}])
               ]
             }
    end

    test "уничтоженное — вид destroyed с подписью и без value, словарь ссылок не нужен" do
      assert wire(Personal.Test.destroyed(contacted(UserID.new())), %{}) == %{
               "title" => "Контакт указан",
               "details" => [
                 destroyed("Владелец"),
                 destroyed("Адрес"),
                 list("Псевдонимы", [%{"kind" => "destroyed"}]),
                 destroyed("Учётная запись"),
                 destroyed("Лимиты")
               ]
             }
    end

    test "вложенное уничтоженное место — destroyed в группе шага, открытые поля открыты" do
      event = planned()

      assert wire(Personal.Test.destroyed(event), %{event.by => "Автор"})["details"] == [
               %{
                 "label" => "Шаги",
                 "kind" => "list",
                 "value" => [
                   %{
                     "kind" => "group",
                     "value" => [
                       %{"label" => "Канал", "kind" => "text", "value" => "sms"},
                       %{"label" => "Статус", "kind" => "text", "value" => "pending"},
                       %{"label" => "Попытки", "kind" => "number", "value" => "1"},
                       %{"label" => "Получатель", "kind" => "destroyed"},
                       %{"label" => "Содержимое", "kind" => "destroyed"}
                     ]
                   }
                 ]
               }
             ]
    end

    test "уничтоженная сторона изменения — элемент destroyed без подписи" do
      payload = Event.HolderChanged.Payload.new(Holder.new!("Анна"), Holder.new!("Аня"))

      assert wire(Personal.Test.destroyed(event(Event.HolderChanged, payload), [:old_value]), %{}) == %{
               "title" => "Владелец сменён",
               "details" => [
                 %{
                   "label" => "Владелец",
                   "kind" => "change",
                   "old" => %{"kind" => "destroyed"},
                   "new" => %{"kind" => "text", "value" => "Аня"}
                 }
               ]
             }
    end
  end

  describe "схема" do
    test "семейство видов Detail с дискриминатором kind, названия от модуля приложения" do
      %OpenApi{components: %Components{schemas: schemas}} = spec()

      kinds = ~w(text number date datetime user ref group list set map change destroyed)
      suffixes = ~w(Text Number Date DateTime User Ref Group List Set Map Change Destroyed)
      titles = Enum.map(suffixes, &"WebEventDetail#{&1}")
      mapping = Map.new(Enum.zip(kinds, titles), fn {kind, title} -> {kind, "#/components/schemas/#{title}"} end)

      assert %{discriminator: %{propertyName: "kind", mapping: ^mapping}, oneOf: one_of} = schemas["WebEventDetail"]
      assert length(one_of) == length(kinds)
      assert Enum.all?(titles ++ ["UserRef"], &Map.has_key?(schemas, &1))
    end

    test "форма вне схемы — отказ" do
      %OpenApi{components: %Components{schemas: %{"WebEventDetail" => schema}}} = spec = spec()

      for detail <- [
            %{"kind" => "number", "value" => 3},
            %{"kind" => "date", "value" => "13.10.2026"},
            %{"kind" => "unknown", "value" => "x"},
            %{"label" => "Автор", "kind" => "user", "value" => %{"id" => "u1"}},
            %{"kind" => "ref", "value" => %{"id" => "i1", "name" => nil}},
            %{"kind" => "group", "value" => [%{"kind" => "text", "value" => 1}]},
            %{"kind" => "set", "value" => [%{"kind" => "number", "value" => 1}]},
            %{"kind" => "map", "value" => [%{"key" => %{"kind" => "text", "value" => "a"}}]},
            %{"kind" => "map", "value" => [%{"kind" => "text", "value" => "a"}]},
            %{"label" => "Название", "kind" => "change", "old" => %{"kind" => "text", "value" => "a"}},
            %{"label" => "Владелец", "kind" => "text", "value" => %{"$destroyed" => true}},
            %{"label" => "Владелец"}
          ] do
        assert {:error, _} = OpenApiSpex.cast_value(detail, schema, spec), inspect(detail)
      end
    end
  end

  # ---

  # Название и сведения — JSON дампа: автор события в словаре ссылок, поля конверта не сверяются.
  # Дамп целиком сверяется со схемой того же `use` (ADR-0064).
  defp wire(%_{by: by} = event, refs) do
    wire =
      event
      |> WebEvent.to_wire(Map.put(refs, by, "Автор"))
      |> Jason.encode!()
      |> Jason.decode!()

    assert_schema(wire, "WebEvent", spec())

    Map.take(wire, ~w(title details))
  end

  defp spec do
    OpenApiSpex.add_schemas(
      %OpenApi{
        info: %Info{title: "Core.Web.Event.DetailsTest", version: "0"},
        paths: %{},
        components: %Components{schemas: %{}}
      },
      [WebEvent]
    )
  end

  defp event(Event.Closed, nil), do: Event.Closed.new(AggID.new(), Version.new(), UserID.new(), At.now!())
  defp event(module, payload), do: module.new(payload, AggID.new(), Version.new(), UserID.new(), At.now!())

  defp contacted(owner) do
    payload =
      Event.Contacted.Payload.new(
        Holder.new!("Анна"),
        %Address{city: Name.new!("Казань")},
        [Holder.new!("Аня")],
        owner,
        %{"склад" => 5}
      )

    event(Event.Contacted, payload)
  end

  defp planned do
    step = %Itinerary.Step{
      channel: "sms",
      status: "pending",
      attempts: 1,
      recipient: Itinerary.Recipient.new!("Иван"),
      content: Itinerary.Content.new!("Код")
    }

    Planned.new(
      Planned.Payload.new([step]),
      Itinerary.ID.new(),
      Version.new!(1),
      Core.EsFixture.UserID.new(),
      At.new!(~U[2026-11-18 09:00:00.000000Z])
    )
  end

  defp day, do: Day.new!(~D[2026-10-13])
  defp moment, do: Moment.new!(~U[2026-10-13 09:30:00.000000Z])

  defp compile_event(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Web.Event,
              unquote(opts)
        end
      end
    )
  end

  defp detail(label, kind, value), do: %{"label" => label, "kind" => kind, "value" => value}
  defp destroyed(label), do: %{"label" => label, "kind" => "destroyed"}
  defp text(label, value), do: detail(label, "text", value)
  defp number(label, value), do: detail(label, "number", value)
  defp group(label, details), do: detail(label, "group", details)
  defp list(label, items), do: detail(label, "list", items)
  defp ref(label, id, name), do: detail(label, "ref", ref_value(id, name))
  defp user(label, id, login), do: detail(label, "user", %{"id" => External.dump(id), "login" => login})

  defp ref_value(id, name), do: %{"entity" => "stockItem", "id" => External.dump(id), "name" => name}
end
