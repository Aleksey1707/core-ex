defmodule Core.Labels.DetailsTest do
  use ExUnit.Case,
    async: true

  alias Core.CodecFixture.Internal, as: InCodec
  alias Core.Es.Event.At
  alias Core.Es.Personal
  alias Core.EsFixture.Itinerary
  alias Core.EsFixture.Itinerary.Event.Planned
  alias Core.EventFixture.AggID
  alias Core.Labels.Details
  alias Core.LabelsFixture.Address
  alias Core.LabelsFixture.Amount
  alias Core.LabelsFixture.AuthorID
  alias Core.LabelsFixture.BareID
  alias Core.LabelsFixture.BaseUnit
  alias Core.LabelsFixture.Contact
  alias Core.LabelsFixture.Count
  alias Core.LabelsFixture.Day
  alias Core.LabelsFixture.Event
  alias Core.LabelsFixture.Ghost
  alias Core.LabelsFixture.Holder
  alias Core.LabelsFixture.ItemID
  alias Core.LabelsFixture.Line
  alias Core.LabelsFixture.Moment
  alias Core.LabelsFixture.Name
  alias Core.LabelsFixture.Parcel
  alias Core.LabelsFixture.Quote
  alias Core.LabelsFixture.Raw
  alias Core.LabelsFixture.Shape
  alias Core.LabelsFixture.Shift
  alias Core.LabelsFixture.SnapshotID
  alias Core.LabelsFixture.Title
  alias Core.LabelsFixture.Unit
  alias Core.LabelsFixture.UserID
  alias Core.PrimFixture.SensitiveLabel
  alias Core.Version

  describe "нагрузка по полям" do
    test "сведения каждого вида — в порядке спеки нагрузки, без скрытого поля" do
      name = Name.new!("Склад")
      count = Count.new!(3)
      amount = Amount.new!("12.50")
      day = Day.new!(~D[2026-10-13])
      moment = Moment.new!(~U[2026-10-13 09:30:00.000000Z])

      payload = Event.Updated.Payload.new(name, count, amount, day, moment, "первая партия", true, 2, "импорт")

      assert Details.build(event(Event.Updated, payload)) ==
               {"Запись изменена",
                [
                  %{label: "Название", kind: :text, value: name},
                  %{label: "Количество", kind: :number, value: count},
                  %{label: "Сумма", kind: :number, value: amount},
                  %{label: "День", kind: :date, value: day},
                  %{label: "Момент", kind: :datetime, value: moment},
                  %{label: "Примечание", kind: :text, value: "первая партия"},
                  %{label: "Срочно", kind: :text, value: "Да"},
                  %{label: "Ранг", kind: :number, value: 2}
                ]}
    end

    test "поле без значения — value: nil со своим видом; boolean false — «Нет»" do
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

      {_title, details} = Details.build(event(Event.Updated, payload))

      assert %{label: "Сумма", kind: :number, value: nil} in details
      assert %{label: "Примечание", kind: :text, value: nil} in details
      assert %{label: "Срочно", kind: :text, value: "Нет"} in details
    end
  end

  describe "поле Enum" do
    test "сведение text с подписью значения" do
      payload = Event.StatusChanged.Payload.new(:active, :draft)

      assert Details.build(event(Event.StatusChanged, payload)) ==
               {"Статус сменён",
                [
                  %{label: "Статус", kind: :text, value: "Активна"},
                  %{label: "Прежний статус", kind: :text, value: "Черновик"}
                ]}
    end

    test "поле без значения — value: nil" do
      payload = Event.StatusChanged.Payload.new(:archived, nil)

      {_title, details} = Details.build(event(Event.StatusChanged, payload))

      assert %{label: "Прежний статус", kind: :text, value: nil} in details
    end
  end

  describe "вложенность" do
    test "struct — группа, список — элементы без подписи, семейство — группа варианта, композит — вид базы" do
      city = Name.new!("Казань")
      title = Name.new!("Болт")
      count = Count.new!(4)
      heading = Title.new!("Срочная отправка")

      payload =
        Event.Shipped.Payload.new(
          %Address{city: city, zip: "420000", checksum: "x1"},
          nil,
          [%Line{title: title, count: count}],
          [count],
          %Shape.Circle{radius: 3},
          heading
        )

      assert Details.build(event(Event.Shipped, payload)) ==
               {"Заказ отправлен",
                [
                  %{
                    label: "Адрес",
                    kind: :group,
                    value: [
                      %{label: "Город", kind: :text, value: city},
                      %{label: "Индекс", kind: :text, value: "420000"}
                    ]
                  },
                  %{label: "Запасной адрес", kind: :group, value: nil},
                  %{
                    label: "Позиции",
                    kind: :list,
                    value: [
                      %{
                        kind: :group,
                        value: [
                          %{label: "Наименование", kind: :text, value: title},
                          %{label: "Количество", kind: :number, value: count}
                        ]
                      }
                    ]
                  },
                  %{label: "Счётчики", kind: :list, value: [%{kind: :number, value: count}]},
                  %{label: "Фигура", kind: :group, value: [%{label: "Радиус", kind: :number, value: 3}]},
                  %{label: "Заголовок", kind: :text, value: heading}
                ]}
    end

    test "вариант семейства — группа полей своего варианта" do
      payload =
        Event.Shipped.Payload.new(
          %Address{city: Name.new!("Казань")},
          nil,
          [],
          [],
          %Shape.Rect{width: 2, height: 5},
          Title.new!("Отправка")
        )

      {_title, details} = Details.build(event(Event.Shipped, payload))

      assert %{label: "Фигура", kind: :group, value: [%{label: "Ширина", value: 2}, %{label: "Высота", value: 5}]} =
               Enum.find(details, &(&1.label == "Фигура"))

      assert %{label: "Позиции", kind: :list, value: []} in details
    end
  end

  describe "семейство Prim-вариантов" do
    test "лист по варианту: текст, plain-виды, ссылка, учётная запись и id; композит — вид базы" do
      phone = Contact.Phone.new!("+7 900")
      code = Contact.Code.new!(42)
      note = Contact.Note.new!("позвонить")
      due = Contact.Due.new!(~D[2026-10-20])
      seen = Contact.Seen.new!(~U[2026-10-20 09:30:00.000000Z])
      item = ItemID.new()
      owner = UserID.new()
      snapshot = SnapshotID.new()

      assert contact_details(phone) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :text, value: "Тел. +7 900"}]}

      assert contact_details(code) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :number, value: code}]}

      assert contact_details(note) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :text, value: note}]}

      assert contact_details(due) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :date, value: due}]}

      assert contact_details(seen) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :datetime, value: seen}]}

      assert contact_details(item) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :ref, entity: :stock_item, value: item}]}

      assert contact_details(owner) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :user, value: owner}]}

      assert contact_details(snapshot) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :text, value: snapshot}]}

      assert contact_details(Contact.Alias.new!(phone)) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :text, value: "Тел. +7 900"}]}
    end

    test "уничтоженное значение — destroyed без value; поле без значения — группа с value: nil" do
      event = event(Event.Reachable, Event.Reachable.Payload.new(Contact.Item.new()))

      assert Details.build(Personal.Test.destroyed(event)) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :destroyed}]}

      assert contact_details(nil) ==
               {"Способ связи указан", [%{label: "Способ связи", kind: :group, value: nil}]}
    end

    test "неподдерживаемый вариант и Prim с custom-видом — ArgumentError с именем модуля" do
      assert_raise ArgumentError, ~r/Core\.LabelsFixture\.Raw: /, fn ->
        contact_details(%Raw{note: "сырой"})
      end

      assert_raise ArgumentError, ~r/Core\.PrimFixture\.SensitiveLabel: /, fn ->
        contact_details(SensitiveLabel.new())
      end
    end

    test "элементы контейнеров и сторона изменения — лист по варианту" do
      phone = Contact.Phone.new!("+7 900")
      code = Contact.Code.new!(7)
      note = Contact.Note.new!("позвонить")

      carried = %Event.Carried.Payload{
        contacts: [phone, code],
        reached: MapSet.new([note]),
        reached_by: %{"код" => code}
      }

      assert Details.build(event(Event.Carried, carried)) ==
               {"Связь подтверждена",
                [
                  %{
                    label: "Способы связи",
                    kind: :list,
                    value: [%{kind: :text, value: "Тел. +7 900"}, %{kind: :number, value: code}]
                  },
                  %{label: "Достигнутые", kind: :set, value: [%{kind: :text, value: note}]},
                  %{
                    label: "Достигнутые по источнику",
                    kind: :map,
                    value: [%{key: %{kind: :text, value: "код"}, value: %{kind: :number, value: code}}]
                  }
                ]}

      changed = %Event.ContactChanged.Payload{old_value: phone, new_value: code}

      assert Details.build(event(Event.ContactChanged, changed)) ==
               {"Способ связи изменён",
                [
                  %{
                    label: "Способ связи",
                    kind: :change,
                    old: %{kind: :text, value: "Тел. +7 900"},
                    new: %{kind: :number, value: code}
                  }
                ]}
    end

    test "фасад: wire события с видимым union: из Prim-вариантов не меняется — dump → load" do
      event = event(Event.Reached, Event.Reached.Payload.new(Contact.Item.new()))

      assert {:ok, ^event} = InCodec.load(Event.ContactFamily, InCodec.dump(event))
    end
  end

  test "спека fields: и text: — текст функцией, у списка — по элементу; скрытое не выходит" do
    count = Count.new!(2)

    payload = %Event.Tagged.Payload{
      origin: %Line{title: Name.new!("Болт"), count: Count.new!(4)},
      tags: ~w(urgent fragile)a,
      count: count,
      trace: "t-1"
    }

    assert Details.build(event(Event.Tagged, payload)) ==
             {"Метки расставлены",
              [
                %{label: "Источник", kind: :text, value: "Позиция"},
                %{
                  label: "Метки",
                  kind: :list,
                  value: [%{kind: :text, value: "urgent"}, %{kind: :text, value: "fragile"}]
                },
                %{label: "Количество", kind: :number, value: count}
              ]}
  end

  test "set: [text: …] — элементы множества текстом функции" do
    payload = %Event.Quoted.Payload{origin: ItemID.new(), origins: [], origin_set: MapSet.new([ItemID.new()])}

    assert {_title, [_origin, _origins, %{label: "Набор источников", kind: :set, value: [item]}]} =
             Details.build(event(Event.Quoted, payload))

    assert item == %{kind: :text, value: "Позиция"}
  end

  test "вложенная структура по полям — сведения по её спеке, скрытое не выходит" do
    name = Name.new!("Коробка")
    count = Count.new!(4)
    payload = Event.Packed.Payload.new(%Parcel{name: name, count: count, note: nil, trace: "t-2"})

    assert Details.build(event(Event.Packed, payload)) ==
             {"Посылка собрана",
              [
                %{
                  label: "Посылка",
                  kind: :group,
                  value: [
                    %{label: "Название", kind: :text, value: name},
                    %{label: "Количество", kind: :number, value: count},
                    %{label: "Примечание", kind: :text, value: nil}
                  ]
                }
              ]}
  end

  describe "множество и словарь" do
    test "множество — элементы по виду элемента по возрастанию, словарь — пары ключ — значение по их видам и подписям" do
      [first, second] = Enum.sort([ItemID.new(), ItemID.new()], &(ItemID.value(&1) <= ItemID.value(&2)))
      limit = Count.new!(7)
      title = Name.new!("Болт")
      count = Count.new!(2)

      payload =
        Event.Grouped.Payload.new(
          MapSet.new([second, first]),
          MapSet.new(~w(draft active archived)a),
          MapSet.new(),
          nil,
          %{second => limit},
          %{active: %Line{title: title, count: count}},
          %{"импорт" => first},
          nil
        )

      assert Details.build(event(Event.Grouped, payload)) ==
               {"Позиции сгруппированы",
                [
                  %{
                    label: "Позиции",
                    kind: :set,
                    value: [
                      %{kind: :ref, entity: :stock_item, value: first},
                      %{kind: :ref, entity: :stock_item, value: second}
                    ]
                  },
                  %{
                    label: "Статусы",
                    kind: :set,
                    value: [
                      %{kind: :text, value: "Активна"},
                      %{kind: :text, value: "В архиве"},
                      %{kind: :text, value: "Черновик"}
                    ]
                  },
                  %{label: "Счётчики", kind: :set, value: []},
                  %{label: "Запасные позиции", kind: :set, value: nil},
                  %{
                    label: "Лимиты",
                    kind: :map,
                    value: [
                      %{
                        key: %{label: "Позиция", kind: :ref, entity: :stock_item, value: second},
                        value: %{label: "Лимит", kind: :number, value: limit}
                      }
                    ]
                  },
                  %{
                    label: "Строки по статусу",
                    kind: :map,
                    value: [
                      %{
                        key: %{kind: :text, value: "Активна"},
                        value: %{
                          kind: :group,
                          value: [
                            %{label: "Наименование", kind: :text, value: title},
                            %{label: "Количество", kind: :number, value: count}
                          ]
                        }
                      }
                    ]
                  },
                  %{label: "Дни", kind: :set, value: nil}
                ]}
    end

    # Порядок обхода `MapSet` и map'ы больше 32 элементов не совпадает с порядком значений.
    test "порядок элементов множества и пар словаря — по значению элемента и ключа, а не по обходу" do
      counts = Enum.map(40..1//-1, &Count.new!/1)
      ids = for _n <- 1..40, do: ItemID.new()
      limits = Map.new(ids, &{&1, Count.new!(1)})

      refute MapSet.to_list(MapSet.new(counts)) == Enum.reverse(counts)

      payload =
        Event.Grouped.Payload.new(MapSet.new(), MapSet.new(), MapSet.new(counts), nil, limits, %{}, %{}, nil)

      {_title, details} = Details.build(event(Event.Grouped, payload))

      assert %{kind: :set, value: items} = Enum.find(details, &(&1.label == "Счётчики"))
      assert Enum.map(items, & &1.value) == Enum.reverse(counts)

      assert %{kind: :map, value: pairs} = Enum.find(details, &(&1.label == "Лимиты"))
      assert Enum.map(pairs, & &1.key.value) == Enum.sort_by(ids, &ItemID.value/1)
    end

    # Порядок термов `%Date{}` — сначала день, потом месяц и год: 2 января раньше 31 декабря.
    test "даты множества — по хронологии, а не по порядку термов" do
      days = Enum.map([~D[2025-12-31], ~D[2026-01-02]], &Day.new!/1)

      payload =
        Event.Grouped.Payload.new(MapSet.new(), MapSet.new(), MapSet.new(), nil, %{}, %{}, %{}, MapSet.new(days))

      refute Enum.sort(Enum.map(days, &Day.value/1)) == Enum.map(days, &Day.value/1)

      {_title, details} = Details.build(event(Event.Grouped, payload))

      assert %{kind: :set, value: [%{kind: :date, value: first}, %{kind: :date, value: second}]} =
               Enum.find(details, &(&1.label == "Дни"))

      assert [first, second] == days
    end
  end

  describe "изменение «было → стало»" do
    test "Core.Es.ValueChanged на Prim — одно сведение change, стороны без подписи" do
      old = Name.new!("Склад")
      new = Name.new!("Склад у реки")
      payload = Event.NameChanged.Payload.new(old, new)

      assert Details.build(event(Event.NameChanged, payload)) ==
               {"Название изменено",
                [%{label: "Название", kind: :change, old: %{kind: :text, value: old}, new: %{kind: :text, value: new}}]}
    end

    test "Core.Es.ValueChanged на Enum — подпись значения; сторона без значения — value: nil" do
      payload = Event.StatusSwitched.Payload.new(nil, :active)

      assert Details.build(event(Event.StatusSwitched, payload)) ==
               {"Статус переключён",
                [
                  %{
                    label: "Статус",
                    kind: :change,
                    old: %{kind: :text, value: nil},
                    new: %{kind: :text, value: "Активна"}
                  }
                ]}
    end

    test "ручной struct с value: [text: …] — текст функцией" do
      payload = %Event.OriginChanged.Payload{
        old_value: %Address{city: Name.new!("Казань")},
        new_value: %Line{title: Name.new!("Болт"), count: Count.new!(4)}
      }

      assert Details.build(event(Event.OriginChanged, payload)) ==
               {"Источник изменён",
                [
                  %{
                    label: "Источник",
                    kind: :change,
                    old: %{kind: :text, value: "Адрес"},
                    new: %{kind: :text, value: "Позиция"}
                  }
                ]}
    end

    test "ручной struct с value: [list: …] — стороны списком элементов" do
      payload = %Event.TagsChanged.Payload{old_value: [], new_value: ~w(urgent)a}

      assert Details.build(event(Event.TagsChanged, payload)) ==
               {"Метки изменены",
                [
                  %{
                    label: "Метки",
                    kind: :change,
                    old: %{kind: :list, value: []},
                    new: %{kind: :list, value: [%{kind: :text, value: "urgent"}]}
                  }
                ]}
    end
  end

  describe "вид id и Prim текстом" do
    test "ref — ссылка с видом записи, user — учётная запись, id — текстом; Prim с текстом — текст функции" do
      item = ItemID.new()
      other = ItemID.new()
      owner = UserID.new()
      author = UserID.new()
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

      assert Details.build(event(Event.Linked, payload)) ==
               {"Позиция связана",
                [
                  %{label: "Позиция", kind: :ref, entity: :stock_item, value: item},
                  %{label: "Запасная позиция", kind: :ref, entity: :stock_item, value: nil},
                  %{label: "Позиции", kind: :list, value: [%{kind: :ref, entity: :stock_item, value: other}]},
                  %{label: "Владелец", kind: :user, value: owner},
                  %{label: "Автор", kind: :user, value: author},
                  %{label: "Снимок", kind: :text, value: snapshot},
                  %{label: "Единица", kind: :text, value: "Килограмм"},
                  %{label: "Базовая единица", kind: :text, value: "Штука"},
                  %{label: "Лимиты", kind: :list, value: nil}
                ]}
    end

    test "map'а с id в ключах — список групп «ключ — значение», вид значения — по самому значению" do
      item = ItemID.new()
      count = Count.new!(5)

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
          %{item => count}
        )

      {_title, details} = Details.build(event(Event.Linked, payload))

      assert %{
               label: "Лимиты",
               kind: :list,
               value: [
                 %{
                   kind: :group,
                   value: [
                     %{label: "Позиция", kind: :ref, entity: :stock_item, value: item},
                     %{label: "Лимит", kind: :number, value: count}
                   ]
                 }
               ]
             } in details
    end

    test "id без Core.Labels.ID — ArgumentError с именем модуля" do
      payload = Event.Unmarked.Payload.new(BareID.new())

      assert_raise ArgumentError, ~r/Core.LabelsFixture.BareID: id без вида в сведениях/, fn ->
        Details.build(event(Event.Unmarked, payload))
      end
    end
  end

  test "нагрузка-Prim — одно сведение с подписью payload:" do
    name = Name.new!("Склад")

    assert Details.build(event(Event.Renamed, name)) ==
             {"Запись переименована", [%{label: "Название", kind: :text, value: name}]}
  end

  test "уничтоженное ПДн-значение — вид destroyed без значения, сторона изменения — элемент destroyed" do
    payload =
      Event.Contacted.Payload.new(
        Holder.new!("Анна"),
        %Address{city: Name.new!("Казань")},
        [Holder.new!("Аня")],
        UserID.new(),
        %{"склад" => 5}
      )

    assert Details.build(Personal.Test.destroyed(event(Event.Contacted, payload))) ==
             {"Контакт указан",
              [
                %{label: "Владелец", kind: :destroyed},
                %{label: "Адрес", kind: :destroyed},
                %{label: "Псевдонимы", kind: :list, value: [%{kind: :destroyed}]},
                %{label: "Учётная запись", kind: :destroyed},
                %{label: "Лимиты", kind: :destroyed}
              ]}

    changed = event(Event.HolderChanged, Event.HolderChanged.Payload.new(Holder.new!("Анна"), Holder.new!("Аня")))

    assert Details.build(Personal.Test.destroyed(changed, [:old_value])) ==
             {"Владелец сменён",
              [
                %{
                  label: "Владелец",
                  kind: :change,
                  old: %{kind: :destroyed},
                  new: %{kind: :text, value: Holder.new!("Аня")}
                }
              ]}
  end

  test "вложенное уничтоженное место — destroyed по пути, открытые поля шага и соседние элементы видны" do
    step = %Itinerary.Step{
      channel: "sms",
      status: "pending",
      attempts: 1,
      recipient: Itinerary.Recipient.new!("Иван"),
      content: Itinerary.Content.new!("Код")
    }

    event =
      Planned.new(
        Planned.Payload.new([step]),
        Itinerary.ID.new(),
        Version.new!(1),
        Core.EsFixture.UserID.new(),
        At.new!(~U[2026-11-18 09:00:00.000000Z])
      )

    assert Details.build(Personal.Test.destroyed(event)) ==
             {"Маршрут спланирован",
              [
                %{
                  label: "Шаги",
                  kind: :list,
                  value: [
                    %{
                      kind: :group,
                      value: [
                        %{label: "Канал", kind: :text, value: "sms"},
                        %{label: "Статус", kind: :text, value: "pending"},
                        %{label: "Попытки", kind: :number, value: 1},
                        %{label: "Получатель", kind: :destroyed},
                        %{label: "Содержимое", kind: :destroyed}
                      ]
                    }
                  ]
                }
              ]}
  end

  test "нагрузка nil — пустые сведения" do
    closed = Event.Closed.new(AggID.new(), Version.new(), UserID.new(), At.now!())

    assert Details.build(closed) == {"Запись закрыта", []}
  end

  test "скрытое и text: не выходят: hidden, text:, union, set и map" do
    item = ItemID.new()
    tagged = ItemID.new()
    keyed = ItemID.new()
    pinned = ItemID.new()
    quoted = ItemID.new()
    quoted_set = ItemID.new()
    count = Count.new!(3)

    payload =
      Event.Blended.Payload.new(
        item,
        %Shape.Pin{item: pinned},
        MapSet.new([tagged]),
        %{keyed => count},
        %Quote{origin: quoted, origins: MapSet.new([quoted_set]), ghost: "скрыто"},
        ItemID.new(),
        BareID.new(),
        :one,
        %Ghost{note: "скрыто"}
      )

    assert Details.build(event(Event.Blended, payload)) ==
             {"Смешанная форма",
              [
                %{label: "Позиция", kind: :ref, entity: :stock_item, value: item},
                %{
                  label: "Фигура",
                  kind: :group,
                  value: [%{label: "Позиция", kind: :ref, entity: :stock_item, value: pinned}]
                },
                %{label: "Метки", kind: :set, value: [%{kind: :ref, entity: :stock_item, value: tagged}]},
                %{
                  label: "Лимиты",
                  kind: :map,
                  value: [
                    %{
                      key: %{label: "Позиция", kind: :ref, entity: :stock_item, value: keyed},
                      value: %{label: "Лимит", kind: :number, value: count}
                    }
                  ]
                },
                %{
                  label: "Цитата",
                  kind: :group,
                  value: [
                    %{label: "Источник", kind: :text, value: "Позиция"},
                    %{label: "Источники", kind: :set, value: [%{kind: :text, value: "Позиция"}]}
                  ]
                }
              ]}
  end

  test "изменение на struct'е: стороны — группа видимых полей, скрытое и text: не выходят" do
    [old_item, new_item, old_origin, new_origin] = for _ <- 1..4, do: ItemID.new()

    payload = %Event.Shifted.Payload{
      old_value: %Shift{item: old_item, origin: old_origin, ghost: "скрыто"},
      new_value: %Shift{item: new_item, origin: new_origin, ghost: "скрыто"}
    }

    assert Details.build(event(Event.Shifted, payload)) ==
             {"Позиция передвинута",
              [
                %{
                  label: "Позиция",
                  kind: :change,
                  old: %{
                    kind: :group,
                    value: [
                      %{label: "Позиция", kind: :ref, entity: :stock_item, value: old_item},
                      %{label: "Источник", kind: :text, value: "Позиция"}
                    ]
                  },
                  new: %{
                    kind: :group,
                    value: [
                      %{label: "Позиция", kind: :ref, entity: :stock_item, value: new_item},
                      %{label: "Источник", kind: :text, value: "Позиция"}
                    ]
                  }
                }
              ]}
  end

  # ---

  defp event(module, payload), do: module.new(payload, AggID.new(), Version.new(), UserID.new(), At.now!())

  defp contact_details(contact), do: Details.build(event(Event.Reachable, Event.Reachable.Payload.new(contact)))
end
