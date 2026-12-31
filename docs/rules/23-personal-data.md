# Персональные данные

- **Область.** `lib/core/prim.ex`, `lib/core/prim/**` (опция `personal:`), `lib/core/codec.ex`
  (`load_composite/3`), `lib/core/field.ex` (`Core.Field`, `personal:` / `subject:`),
  `lib/core/es/personal.ex`, `lib/core/es/personal/**` (план мест, маркеры, шифрование), шифрование
  и расшифровка в `lib/core/es/store.ex`, flush write-репозиториев, резерв ключа из ПДн
  (`lib/core/es/key_reservation.ex`), снапшоты
  (`lib/core/es/aggregate/repo/pg/snapshot.ex`), `lib/core/es/event/message.ex`; у потребителя —
  Prim с персональными данными (ПДн), события с ними, подписчик на топик своего приложения и своя
  реализация хранилища ключей.
- **Читать перед.** Новым Prim, значение которого — ПДн; ПДн-местом в структуре или нагрузке
  события; переводом Prim с ПДн с `sensitive:` на `personal:`; правкой редакции значения Prim в
  выводе; апкастером, `evolve/2` / `project/1`, golden-фикстурой и тестом события с ПДн-местом;
  правкой записи или чтения событий и outbox; `from_message:` подписчика на события своего
  приложения; конфигурацией KEK, своей реализацией или правкой хранилища ключей.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`; термины («ПДн-место», «ПДн-значение»,
  «Субъект данных», «Уничтожение ключа субъекта») — `CONTEXT.md`, «Персональные данные»;
  «Тип чтения», «Тип записи» — `CONTEXT.md`, «Значения».

Механизм — ПДн в событиях под ключом субъекта и уничтожение ключа (ADR-0072…0079, ADR-0097). Нормы
слоёв живут в их файлах со ссылкой сюда; нормы приложения —
`deps/core/docs/rules/app/23-personal-data.md`.

## Разметка

Prim, значение которого — ПДн, MUST объявляться `personal: true` (default `false`), а не
`sensitive: true`: значение скрыто в выводе так же, а read-путь открыт. Опция есть у всех
обёрток (`Prim.String` / `Integer` / `Decimal` / `UUID` / `DateTime` / `Date` / `Compose`),
интроспекция — `__domain_personal__/0`.

| Свойство | `personal: true` | `sensitive: true` |
|---|---|---|
| `Core.View`, Redump | значение проходит — ПДн показываются клиенту | `CompileError` / поле вырезается |

Флаги независимы, оба вместе MAY: значение скрыто в выводе и закрыто для read-пути.
Скрытие значения в `inspect/1` и `detail` отказа `new`, наследование в `Prim.Compose` —
контракт опции `11-domain.md`, «Prim (доменный примитив)»; отличие от `sensitive:` по выводу —
`12-errors.md`, «Чувствительные данные».

```elixir
# плохо — sensitive закрывает read-путь: телефон клиента не показать в View
use Core.Prim.String,
  name: first_line(@moduledoc),
  max_len: 32,
  sensitive: true

# хорошо
use Core.Prim.String,
  name: first_line(@moduledoc),
  max_len: 32,
  personal: true
```

Ошибку базы `Core.Codec.load_composite/3` отдаёт вместо ошибки композита и редактирует по флагу
композита (`sensitive:` или `personal:`), а не базы: композит с флагом над обычной базой сырое
значение в `detail` не отдаёт.

Чем ПДн отличаются от секрета и что помечать `sensitive:` — `12-errors.md`, «Чувствительные
данные»; вывод ПДн в логи, span'ы и отчёт о падении — `21-observability.md`, «Персональные
данные в выводе».

Проверяется: `test/core/prim/personal_test.exs` — редакция, наследование и `CompileError` при
понижении; `test/core/codec_test.exs`, describe «load_composite/3»; `test/core/view_test.exs` и
`test/core/codec/redump_test.exs` — personal-Prim на read-пути.

### ПДн-место

ПДн объявляется у Prim или у поля в общей декларации типа — структуре по полям, нагрузке события —
опцией `personal: true` (`11-domain.md`, «Структура по полям»). **ПДн-место** — позиция значения,
которая шифруется одним куском; на ней же после уничтожения ключа стоит уничтоженное значение.
Обход декларации находит места рекурсивно:

- `personal: true` у поля — всё значение места, спуск внутрь не идёт;
- `personal: true` у спеки элемента (`list: [prim: X, personal: true]`) — место элемента или
  значения;
- Prim с `personal: true` — место-лист на каждом своём месте, включая поля вложенной сущности;
- `entity:` с общей декларацией — спуск в её поля; `union:` с ПДн в декларативных вариантах —
  только `personal: true` (шифруется всё значение варианта; `personal: false` — `CompileError` с
  путём), `union:` без ПДн в вариантах и `type: :map` в нагрузке события требуют явного
  `personal: true` (шифруется всё значение) или `personal: false` (ПДн внутри нет); `entity:` без
  `__core_fields__/0` — так же. В Codec-плагине по полям поле вида `type: :map` без объявленного
  `personal:` — непрозрачный wire-контейнер, маркеры `$pd` в нём не разбираются;
- `list:` — место на каждом элементе, значения `map:` — на каждом значении; `set:` и ключ `map:`
  с ПДн-листом поднимают границу до контейнера — шифруется весь `set:`/`map:`;
- `enum:` и `type:` сами ПДн не бывают.

`personal: false` не отменяет место, созданное Prim или полем с `personal: true`. Открытая часть
вложенного объекта остаётся читаемой: маршрут, статусы и попытки шага переживают уничтожение
получателя.

```elixir
# плохо — ПДн получателя и содержимого шага уходят в историю открытыми
use Core.Struct,
  fields: [
    channel: [type: :string],
    recipient: [prim: Order.Phone],
    content: [prim: Order.Comment]
  ]

# хорошо — Phone и Comment объявлены personal: true: каждое их место ПДн, открытые поля шага рядом
use Core.Struct,
  fields: [
    channel: [type: :string],
    status: [type: :string],
    attempts: [type: :non_neg_integer],
    recipient: [prim: Order.Phone],
    content: [prim: Order.Comment]
  ]
```

### Субъект ПДн-места

`subject:` выбирает субъекта поддерева, но ПДн не создаёт (ADR-0073, ADR-0097). Ближайший
`subject:` перекрывает внешний, корневой — `:aggregate_id`:

- `:aggregate_id` — субъект — сам агрегат события (агрегат-лицо);
- `{:payload, поле}` (в нагрузке — просто имя поля) — поле нагрузки верхнего уровня: контакт
  получателя в заказе;
- `{:local, поле}` (в структуре — просто имя поля) — соседнее поле той же структуры: у шага списка
  свой субъект.

Субъект — UUID-Prim или `Prim.Compose` над ним, открыт в wire и сам не ПДн; поле-субъект
`subject:` не несёт. У каждого ПДн-места ровно один субъект; ПДн разных лиц в одном событии MAY —
каждое место со своим субъектом. Список значений разных субъектов не выражается: такие данные
делятся на поля или события.

```elixir
use Core.Es.Event.Payload,
  fields: [
    recipient_id: [prim: Order.RecipientID],
    phone: [prim: Order.Phone, subject: {:payload, :recipient_id}],
    comment: [prim: Order.Comment, optional: true]
  ]

# вложенное место: субъект — соседнее поле шага, по умолчанию :aggregate_id
defmodule Step do
  use Core.Struct,
    fields: [
      owner_id: [prim: Order.RecipientID],
      phone: [prim: Order.Phone, subject: {:local, :owner_id}],
      content: [prim: Order.Comment]
    ]
end
```

Сборка (`CompileError`) ловит:

- `subject:` в поддереве без ПДн-места и переопределение `subject:` под `personal: true`;
- субъект — не `Prim.UUID` и не `Prim.Compose` над ним; у `:aggregate_id` это проверяет
  `use Core.Es.Event` по `aggregate_id:` семейства;
- поле с `subject:` в роли субъекта, субъект, который сам ПДн, `subject:` на несуществующее поле
  или на само себя;
- обязательное ПДн-место при необязательном субъекте;
- непрозрачный тип без `personal: true` / `personal: false`;
- wire-ключ, начинающийся с `$`, — у любой нагрузки, с ПДн и без: форма `{"$pd": …}`
  зарезервирована.

`nil` в поле-субъекте при непустом ПДн-значении не записывается: такую нагрузку отвергают guard
`new/N`, `draft/1` и голова `dump` кодека событий (нагрузка, собранная литералом мимо `new/N`).
`nil` необязательного ПДн-места остаётся `null` без шифрования.

`Inspect` скрывает каждое ПДн-место плейсхолдером `%Core.Es.Personal.Hidden{}`, а не всё поле:
открытые поля и открытая часть списка остаются в выводе. Ошибка `load` под ПДн-местом — с
отредактированным `detail` всей cause-цепочки, какого бы вида ни было место; путь ошибки
(`field`, `index`, `key`) остаётся, значения — нет.

Кодек событий на `dump` не шифрует: обходчик по ПДн-плану заменяет каждое значение маркером
`%Core.Es.Personal.Marker{}` — идентификатор субъекта и wire-значение места. JSON маркер не
кодирует (`Jason.Encoder` поднимает исключение без значения), `inspect/1` показывает только
субъекта. ПДн-план по событиям — пути и субъекты, в том числе вложенные места, — отдаёт
`__es_personal__/0` кодека событий: `%{Событие => [%{path: путь, subject: субъект}]}`, путь — атомы
wire-ключей и `:each` для элемента `list:`/значения `map:`, субъект — `:aggregate_id` или
`{:path, путь}` (ADR-0097).

Проверяется: `test/core/es/personal/plan_test.exs` — места, субъекты и `CompileError` разметки;
`test/core/es/event/payload_personal_test.exs`;
`test/core/es/event/codec_personal_test.exs`, describe «dump» и «нагрузка».

## Форма в хранении и доставке

ПДн-значение ПДн-места лежит в `es_events` и outbox шифротекстом под ключом субъекта —
`{"$pd": "<base64>"}` на этом месте, на любой глубине (ADR-0073, ADR-0097). Кодек событий чист и
отдаёт маркеры, шифруют писатели wire-формы в транзакции записи тем же портом хранилища ключей.

| Где | Форма | Шифрует |
|---|---|---|
| `es_events.payload` | `{"$pd": …}` на каждом ПДн-месте | `Core.Es.Store.append` — маркеры всех строк пачки одним вызовом `seal` |
| `outbox.payload`, тело сообщения | `{"$pd": …}` на каждом ПДн-месте | flush write-репозитория — отдельный проход `seal` по записям после `Store.append` и резервов, до `outbox_repo().append` |
| `es_snapshots.state` | у агрегата с ПДн и всеми местами под `:aggregate_id` — шифротекст состояния целиком под ключом `aggregate_id` | запись снапшота после commit — одним `seal` (`13-repos.md`, «Снапшоты») |
| интеграционное событие | открыто | никто: ПДн-мест в нём нет |
| строка state-stored агрегата | открыто | никто: её стирает `update` / `delete` |

Заголовки и ключ сообщения (`name`, `aggr_id`, `event_id`) открыты. Шифротекст привязан к месту:
AAD — `event_id` и путь от корня `payload` — wire-ключи, индексы `list:` и ключи `map:`; открытый
текст — JSON wire-значения места. У верхнеуровневого поля адрес прежний, поэтому записанная до
разметки история читается как раньше.

- Ключ субъекта создаётся в транзакции записи: откат убирает его вместе с событиями.
- Отказ `seal` — `:subject_destroyed` или сбой хранилища — уходит вызывающему, транзакция
  откатывается; `Es.Transact` не повторяет ни то, ни другое.
- Маркер уничтоженного значения на записи — `ArgumentError` с полем и `event_id`, без значения:
  `%Destroyed{}` в новое событие не попадает («Уничтоженное ПДн-значение»).
- `<Aggregate>.Outbox.from_event/1` чиста и отдаёт запись с маркером; писать такую запись мимо
  flush MUST NOT — `Jason.Encoder` маркера поднимает исключение без значения
  (`14-events-outbox.md`, «Aggregate → Outbox.Record»).
- Строки, записанные открытыми до разметки поля, остаются открытыми и читаются как раньше:
  инструмента переписывания нет.

Расшифровка — шаг пакетной загрузки `Core.Es.Store` до апкаста и `load`: все `$pd` пачки уходят
одним вызовом `open`, открытое значение встаёт на место `$pd`, уничтоженный ключ даёт
`{"$pd": null}`. Шаг проходят свёртка и хвост со снапшотом, `page_stream`, пачка проекции,
`Core.Es.Store.Test.events!/2` и сообщение брокера («Подписчик того же приложения»); тег, не
объявленный проекцией, пропускается без расшифровки.

Собственный рабочий набор библиотеки `test/support/fixtures/events_sealed/**` — фикстуры этого
шага загрузки, не golden-набор `Core.Es.EventCompatCase`: запечатанный `$pd` в них норма
(`14-events-outbox.md`, «Golden-фикстуры»).

| Исход | Свёртка (`get`, `get_decision`, …) | `page_stream` | Пачка проекции |
|---|---|---|---|
| ключ уничтожен | `%Destroyed{}` | `%Destroyed{}` | `%Destroyed{}` |
| сбой хранилища ключей | `{:error, %Error{kind: :app}}` | `{:error, _}` на страницу | повтор |
| значение не открылось — `:unreadable_personal_value` (`ns: :es`, `:domain`) | `Core.Exc` | `{:error, _}` на страницу | повтор |
| исключение апкаста или `load` на строке с расшифрованным `$pd` — `:upcast_raised` (`ns: :es`, `:app`) | `Core.Exc` | `{:error, _}` на страницу | повтор |

Из-за уничтожения ключа не становится нечитаемым ни одно событие. `:unreadable_personal_value`
— неизвестный ключ, изменённый шифротекст или AAD: потеряно хранилище ключей, восстановлена старая
копия или чужой KEK; `detail` — `event_id` и wire-ключ поля. Что несёт `:upcast_raised` —
`21-observability.md`, «Персональные данные в выводе».

Проверяется: `test/core/es/personal/events_test.exs` — `$pd` в строке `es_events` и записи outbox,
открытое и уничтоженное значение на путях чтения обоих видов агрегатов, два субъекта в событии,
`:subject_destroyed` без повтора, открытые строки до разметки, `:unreadable_personal_value`,
`:upcast_raised`; `test/core/es/personal/events_projection_test.exs` — пачка проекции,
`:upcast_raised` страницы и пачки, сбой хранилища на записи и чтении;
`test/core/es/personal/events_race_test.exs` — гонка записи с уничтожением ключа.

## Уничтоженное ПДн-значение

Уничтожение ключа субъекта не делает событие нечитаемым: на каждом ПДн-месте стоит явное
уничтоженное ПДн-значение (ADR-0074, ADR-0097). Открытая часть нагрузки — соседние поля, открытые
элементы списка — остаётся читаемой.

| Где | Форма |
|---|---|
| после `load` | `%Core.Es.Personal.Destroyed{}` на ПДн-месте любого вида, включая вложенное |
| у апкастера (wire до `load`) | `{"$pd": null}` |
| в `payload` страницы событий (`Core.Web.Event`) | `{"$destroyed": true}` по пути места |
| в сведениях страницы событий (`labels: true`) | вид `destroyed` с подписью, без `value` |

Клиенту страницы событий форму отдаёт `to_wire/2` модуля с `use Core.Web.Event`: он снимает маркеры
дампа сам — живое ПДн-значение уходит открытым wire-значением, уничтоженное — `{"$destroyed": true}`
по пути (ключ `camelize` не меняет). Схема `payload` открытая: называет значение и признак
уничтожения, структурной формы у неё нет (`DEBT.md`, «`payload` в OpenAPI-схеме события — открытая
схема»). `{"$pd": null}` — форма хранения и клиенту не уходит. Свой
`Jason.encode(OutCodec.dump(event))` мимо `Core.Web.Event` на маркере отказывает без значения в
тексте. Сведения события (`Core.Labels.Details`) отдают место с `%Destroyed{}` сведением
`%{label, kind: :destroyed}` без значения, сторону изменения — элементом `%{kind: :destroyed}`: вид
задаёт форму `value`, и схемы прежних видов не меняются.

Проверяется: `test/core/web/event_test.exs`, describe «ПДн-значение»;
`test/core/web/event/details_test.exs`, describe «ПДн-значение».

`%Destroyed{}` — struct без полей: ни ключа, ни субъекта, ни длины, экземпляры равны. Тип чтения
(`t()`) нагрузки и структуры получает `| Core.Es.Personal.Destroyed.t()` на каждом ПДн-месте;
тип записи (`write_t()`), `@spec new` и guard `new/N` — нет: тип чтения шире типа записи.

- `evolve/2`, `decide/2` и `project/1` MUST разбирать `%Destroyed{}` на каждом ПДн-месте, включая
  вложенное: функция Prim над ним — `FunctionClauseError` только на событии уничтоженного ключа.
- Уничтоженное значение MUST NOT записываться в новое событие: `new/N`, `draft/1` и guard `dump`
  его не принимают, фасад не дампит. Команде, которой нужно уничтоженное ПДн, — доменный отказ
  потребителя.
- Апкастер MAY переносить `{"$pd": null}` как есть, в том числе на новые места после разделения
  поля; строковая операция над ним MUST NOT — событие станет нечитаемым.
- Места состояния отдельной разметки не требуют: `@type t` структуры уже допускает `%Destroyed{}`
  на каждом ПДн-месте (`11-domain.md`, «Структура по полям»). Отдельного флага `destroyable:`
  больше нет — второй флаг рассогласовался бы с ПДн (ADR-0097). Ручной `defstruct` дописывает
  `| Destroyed.t()` в `@type t` сам.

```elixir
# плохо — функция Prim над уничтоженным значением: свёртка падает после уничтожения ключа
def evolve(state, %Event.HolderSet{payload: payload}),
  do: %{state | holder_name: Holder.value(payload.holder)}

# хорошо — значение места хранится как есть, уничтоженное разбирается паттерном там, где нужно ПДн
use Core.Struct,
  fields: [id: [prim: ID], holder: [prim: Holder, optional: true]]

def evolve(state, %Event.HolderSet{payload: payload}), do: %{state | holder: payload.holder}

def decide(%Cmd.Notify{}, %__MODULE__{holder: %Destroyed{}}),
  do: {:error, Errors.domain(__MODULE__, :holder_destroyed, nil)}

# плохо — строковая операция над маркером уничтоженного значения в апкастере
def upcast("order.created.v1", envelope),
  do: %{"name" => String.split(field(field(envelope, :payload), :full_name)) |> hd()}

# хорошо — маркер переносится как есть
def upcast("order.created.v1", %{"payload" => %{"full_name" => %{"$pd" => nil} = destroyed}}),
  do: %{"first_name" => destroyed, "last_name" => destroyed}
```

Ошибки `load` (`ns: :codec`, `module` — модуль нагрузки, `detail: %{field: поле}`):

| Wire места | Исход |
|---|---|
| `{"$pd": null}` на ПДн-месте | `%Destroyed{}` — до разбора вида и варианта |
| `{"$pd": null}` вне ПДн-места | `:invalid_value` |
| `{"$pd": "<строка>"}` в любом месте нагрузки события | `:sealed_personal_value` |
| `null` необязательного ПДн-места | `nil` |
| открытое значение | грузится как раньше |

У `union:`-поля с `personal: true` уничтоженное значение возвращается до выбора варианта: Codec
варианта не вызывается. В Codec-плагине по полям поле вида `type: :map` без объявленного
`personal:` — wire-контейнер: маркер `$pd` в нём не разбирается и грузится как есть
(`11-domain.md`, «Плагин по полям»); с `personal: false` маркер — отказ.

Проверяется: `test/core/es/event/codec_personal_test.exs`, describe «load»;
`test/core/es/personal/recursive_sealing_test.exs` — вложенные места после уничтожения ключа.

## Состояние в памяти

Уничтожение ключа процессы агрегата не извещает (ADR-0076): процесс на id агрегата с ПДн в
событиях держит свёрнутое состояние не дольше `state_max_age:` от полного чтения (по умолчанию
5 минут), а старше предела выбрасывает его, и команда идёт полным `get_decision`, которое даёт
уничтоженные значения (`13-repos.md`, «Процесс агрегата»).

- Команды решают от состояния с ПДн уничтоженного субъекта не дольше предела, и память процесса
  держит его не дольше предела: без команд процесс уходит, как только состояние устарело.
- Освобождённую память — копии состояния до сборки мусора, незанулённые страницы — библиотека не
  зануляет и сборку мусора не форсирует: это не форма, которую хранит `:core`, как swap и дамп
  памяти.
- Отчёт о падении процесса такого агрегата печатает вместо состояния и последнего сообщения тип,
  `aggregate_id`, версию и модуль команды. `reason` и стек — как есть: аргументы верхнего кадра
  исключения в `decide` / `evolve` (команда, состояние) печатают отчёт процесса, отчёт супервизора
  и exit вызывающего, и ПДн в них остаются под `Inspect` Prim (`21-observability.md`,
  «Персональные данные в выводе»).

В state-stored строке живое ПДн остаётся открытым (таблица выше), а `%Destroyed{}` хранится как
`{"$pd": null}` на любой глубине: маппинг — `Core.Es.Personal.State.dump/1` / `load/1`, хранилище
ключей не зовётся, ключ `$pd` в такой строке зарезервирован. Проверяется:
`test/core/es/personal/state_test.exs`; `test/core/repo/pg/state_stored_test.exs`, describe
«ПДн в строке».

Проверяется: `test/core/es/aggregate/process/server_test.exs`, describe «stale?/3» и
«stale_in/3»; `test/core/es/aggregate/process_test.exs`, тесты «состояние старше state_max_age:
выбрасывается» и «без команд процесс уходит, как только состояние устарело».

## Хранилище ключей

Порт `Core.Es.Personal.KeyStore` шифрует, расшифровывает, считает индекс и уничтожает ключ
субъекта сам: ключ субъекта порт не покидает (ADR-0075). Операции `seal` / `open` / `index` —
пачками, `destroy` — одним субъектом; ответ — в порядке пачки, сбой хранилища —
`{:error, %Error{kind: :app}}` на всю пачку; формы и исходы — moduledoc
`Core.Es.Personal.KeyStore`. Библиотека зовёт порт только через фасад `Core.Es.Personal.Port`: он
резолвит реализацию `Core.Config.key_store/0` и эмитит telemetry `[:es, :personal, :call]` и
`[:es, :personal, :open]` (moduledoc `Core.Es.Personal.Port`).

### Своя реализация порта

Встроенная реализация `Core.Es.Personal.KeyStore.Pg` работает по умолчанию; потребитель с
требованием СКЗИ, Vault или KMS подменяет порт целиком —
`config :core, Core.Es.Personal.KeyStore, Project.KeyStore`. Её тесты — контрактный набор и
golden своей схемы (`19-testing.md`, «Хранилище ключей»). Своя реализация MUST:

- отвечать на запись ПДн уничтоженного субъекта `Core.Es.Personal.KeyStore.subject_destroyed/1`;
- отдавать неизвестный ключ как `:unreadable`, а не `:destroyed`: потеря хранилища или откат на
  старую копию не выглядят уничтожением;
- начинать шифротекст своей версией схемы: шифротекст открывает только записавшая его
  реализация, и смена реализации на живых данных MUST NOT.

Реализация мимо транзакции вызывающего MAY оставлять ключ-сироту после отката: уничтожает она
необратимо.

```elixir
# плохо — ключа нет в хранилище, а ответ — «уничтожен»: потеря хранилища выглядит уничтожением
defp outcome(nil = _key), do: :destroyed

# хорошо
defp outcome(nil = _key), do: :unreadable
defp outcome(%{destroyed?: true}), do: :destroyed
```

Проверяется: `test/core/es/personal/key_store/contract_test.exs` — набор на встроенной
реализации; `test/core/config_test.exs`, describe «key_store/0» и «validate!/0».

### Встроенная реализация

- Таблица `es_subject_keys` — в базе `Core.Config.dao()` рядом с `es_events`, DDL —
  `Core.Es.Personal.KeyStore.Migration`; миграция и восстановление —
  `deps/core/docs/rules/app/18-migrations.md`, «Таблицы библиотеки».
- Ключ субъекта создаётся в транзакции вызывающего: откат убирает его вместе с событиями. Гонку
  создания решают уникальный индекс по субъекту, вставка в порядке субъектов и одно
  перечитывание; не вышло — `:key_unresolved`.
- Строки ключей пачки `seal/1` читает `FOR SHARE` в порядке субъектов — байтовом, как
  `Enum.sort/1` над дампами (`COLLATE "C"`), при любом плане запроса: уничтожение ждёт commit
  записи, запись после commit уничтожения получает `:subject_destroyed`.
- Уничтожение стирает обёрнутый ключ и оставляет строку следом: субъект без ключа получает след,
  повтор — `:ok` без перезаписи первой даты.
- Кеша ключей нет: запрос — на пачку, развёртка — на каждое обращение; уничтожение действует на
  всех нодах с commit.
- Оценка встроенного шифра по модели угроз — `deps/core/docs/rules/app/23-personal-data.md`,
  «Эксплуатация».

Проверяется: `test/core/es/personal/key_store/pg_test.exs` — сбой хранилища, `:kek_unknown`,
откат ключа, golden схемы `1`; `test/core/es/personal/key_store/race_test.exs` — гонки создания
ключа, уничтожения с записью и порядок блокировок пачки при последовательном чтении.

### KEK и секрет индекса

```elixir
config :core, Core.Es.Personal.KeyStore.Pg,
  keks: %{1 => "<base64 32 байт>", 2 => "<base64 32 байт>"},
  current_kek: 2,
  index_secret: "<base64 32 байт>"
```

- `keks:` — набор версий KEK: уникальные положительные целые, ключи по 32 байта. Новые ключи
  субъектов оборачивает `current_kek:`, остальные версии только разворачивают.
- KEK MUST NOT совпадать с `secret_key` `Core.Security.Secret` и MUST NOT лежать в базе.
- Версия KEK строки, которой нет в `keks:`, — `:kek_unknown` (`:app`) на всю пачку расшифровки, с
  повтором: ошибка конфигурации не выглядит уничтожением. Удалять версию из `keks:`, пока под
  ней есть живые ключи, MUST NOT: число ключей под версией даёт `status/0` («Перевёртка и
  статус»).
- `index_secret:` — 32 байта, отдельно от KEK и без версии; не ротируется. Хранится и копируется
  наравне с KEK.
- Сборка конфигурацию не требует. Приложение с ПДн на встроенной реализации MUST звать
  `Core.Es.Personal.KeyStore.Pg.ensure_configured!/0` в `start/2`: без конфигурации первая
  операция поднимает `ArgumentError` уже под трафиком.

```elixir
# плохо — форма конфигурации всплывёт на первой записи ПДн
def start(_type, _args), do: Supervisor.start_link(children(), strategy: :rest_for_one)

# хорошо
def start(_type, _args) do
  Core.Es.Personal.KeyStore.Pg.ensure_configured!()
  Supervisor.start_link(children(), strategy: :rest_for_one)
end
```

Проверяется: `test/core/es/personal/key_store/config_test.exs`.

### Перевёртка и статус

Ротацию KEK встроенная реализация ведёт двумя своими функциями, а не операциями порта: KEK — её
дело, шва «поставщик KEK» у порта нет (ADR-0075). Оператор зовёт их через
`mix es.personal.rewrap`; порядок ротации — `deps/core/docs/rules/app/23-personal-data.md`,
«Ротация KEK».

| Функция | Ответ |
|---|---|
| `Core.Es.Personal.KeyStore.Pg.rewrap(opts)` | `Result.t(non_neg_integer())` — число перевёрнутых ключей |
| `Core.Es.Personal.KeyStore.Pg.status()` | `Result.t(%{версия => число})` — живые ключи по версиям KEK |

- Пачка `rewrap/1` — до `batch_size:` (по умолчанию 500) живых ключей под нетекущей версией, в
  своей транзакции, `FOR UPDATE` в порядке идентификатора, без `SKIP LOCKED`: с ним прогон
  кончался бы при оставшихся строках.
- Ключ оборачивается текущим KEK с новым nonce, AAD — идентификатор ключа и новая версия. Цикл —
  до пустой пачки; `on_batch:` получает число перевёрнутых с начала прогона после commit пачки.
- Обрыв пачки — `{:error, _}` без повтора внутри: пачка откатывается, закоммиченные остаются, и
  повторный запуск продолжает с места остановки. `Es.Transact` не участвует. Ключ под версией
  вне `keks:` — `:kek_unknown`.
- Пачка держит блокировку своих строк: запись ПДн и уничтожение субъектов пачки ждут её commit.
  Внутри чужой транзакции пачки — точки сохранения, и блокировки держатся до её commit, поэтому
  `rewrap/1` MUST NOT звать в транзакции: там он поднимает `ArgumentError`.
- `status/0` считает только строки с обёрнутым ключом: следы не в счёт. Версия из `keks:` без
  ключей — `0`, версия строк вне `keks:` в ответе тоже есть.
- Метрик и span'ов у перевёртки нет: «сколько осталось» отвечает `status/0`.

```elixir
# плохо — пачки внутри чужой транзакции: блокировки всех пачек держатся до её commit
Transact.run(DAO, fn -> Core.Es.Personal.KeyStore.Pg.rewrap([]) end)

# хорошо
{:ok, _count} = Core.Es.Personal.KeyStore.Pg.rewrap(batch_size: 500)
```

Проверяется: `test/core/es/personal/key_store/rewrap_test.exs` — перевёртка двух версий,
продолжение прерванного прогона, откат оборванной пачки, `ArgumentError` в транзакции, статус
со следами, `:kek_unknown` после удаления версии;
`test/mix/tasks/es_personal_rewrap_test.exs`.

### Физический след

Обёрнутый ключ уничтоженного субъекта остаётся в мёртвом кортеже `es_subject_keys`, WAL,
WAL-архиве, репликах и копиях и читается, пока жив KEK его версии (ADR-0075, «Цена»). Запросы с
обёрнутым ключом встроенная реализация шлёт с `log: false`, но telemetry Ecto (`[..., :repo,
:query]`) получает их параметры и строки. Обработчик telemetry Ecto MUST NOT печатать параметры
и результат запросов к `es_subject_keys`. Восстановление из копии — повтор уничтожения по актам
(`deps/core/docs/rules/app/23-personal-data.md`, «Эксплуатация»).

Индекс резерва ключа из ПДн (`13-repos.md`, «Резервы ключей») после снятия так же остаётся в
мёртвом кортеже `es_key_reservations`, WAL-архиве, репликах и копиях (ADR-0077, «Цена»): снятие
очищает живую таблицу, а не следы. Без секрета индекса след непрозрачен; копия базы вместе с
секретом раскрывает перебором индексы ключей с малым пространством значений, например телефонов.
Поэтому секрет индекса хранится вне базы и её копий, наравне с KEK
(`deps/core/docs/rules/app/23-personal-data.md`, «Секрет индекса»).

```elixir
# плохо — обработчик печатает параметры: обёрнутый ключ уходит в лог
def handle_event(_event, _measurements, %{query: query, params: params}, _config),
  do: Logger.debug("sql: #{query} params=#{inspect(params)}")

# хорошо — запрос и длительность без параметров
def handle_event(_event, %{total_time: time}, %{query: query}, _config),
  do: Logger.debug("sql: #{query} time=#{time}")
```

## Уничтожение ключа субъекта

`Core.Es.Personal.destroy_key(subject_id, by, context)` → `Result.unit()` — один шаг, окончательный
(ADR-0076). `subject_id` и `by` — UUID-Prim (`Prim.UUID` или `Prim.Compose` над ним); `by` и права —
забота usecase (`deps/core/docs/rules/app/23-personal-data.md`, «Usecase уничтожения»). Транзакция —
вызывающего, если открыта, иначе своя; ключ уничтожен в момент её commit.

В транзакции операция:

1. зовёт `destroy` порта: обёрнутый ключ стирается, строка остаётся следом, субъект без ключа
   получает след — поздняя запись его ПДн получает `:subject_destroyed`;
2. пишет событие уничтожения ключа, если его нет в потоке субъекта, — и при повторе, и для
   субъекта без ключа (ADR-0079).

| Ситуация | Исход |
|---|---|
| первый вызов | `:ok`, след и событие |
| повтор, событие уже в потоке | `:ok` без записи; первая дата уничтожения не меняется |
| субъект без ключа | `:ok`, след и событие |
| сбой хранилища | `{:error, %Error{kind: :app}}` вызывающему без лога, событие не пишется |
| откат транзакции вызывающего | ни следа, ни события; своя реализация порта мимо транзакции — ключ уничтожен необратимо, повтор идемпотентен |

Событие уничтожения ключа — `Core.Es.Personal.Event.KeyDestroyed` кодека
`Core.Es.Personal.Event.Codec`:

- поток субъекта: тип агрегата `"core.subject"`, тег `"core.subject.key_destroyed"`, `aggregate_id`
  — `Core.Es.Personal.SubjectID`, версия `1`, нагрузки нет;
- `by` — `Core.Es.Personal.ActorID`, `at` — момент вызова;
- пишет его `Core.Es.Store.append`; в outbox оно не идёт, страница потока его не отдаёт;
- проекция с ПДн объявляет его в `events:` и по нему чистит read-модель — `22-projections.md`,
  «Персональные данные».

Тип `"core.subject"` зарезервирован: кодек с этим `type:` вне библиотеки MUST NOT — `CompileError`
сборки кодека (`use Core.Es.Event.Codec`). В `plugins:` фасада кодек субъекта не входит: поток
субъекта пишет и читает сам кодек событий, фасад приложения он получает только для вложенных Prim.
Строки потока субъекта остаются в `es_events` навсегда — контракт хранения.

Гонку уничтожения с записью ПДн того же субъекта решает блокировка строки ключа: событие либо
записано раньше и уничтожено, либо получает `:subject_destroyed` («Встроенная реализация»).
Несколько субъектов одной транзакцией SHOULD уничтожаться в порядке сортировки их дампа — так же,
как запись ПДн блокирует и создаёт ключи пачки: произвольный порядок против конкурентного
`append` с несколькими субъектами даёт взаимную блокировку, и Postgres обрывает одну из
транзакций исключением.

```elixir
# плохо — порядок субъектов из ввода: встречный append ловит взаимную блокировку
Enum.reduce_while(subject_ids, :ok, &destroy_next(&1, &2, by, context))

# хорошо
subject_ids
|> Enum.sort_by(&InCodec.dump/1)
|> Enum.reduce_while(:ok, &destroy_next(&1, &2, by, context))
```

Проверяется: `test/core/es/personal/destroy_key_test.exs` — след, событие, повтор, откат;
`test/core/es/personal/key_store/race_test.exs` — уничтожение в порядке дампа против записи пачки;
`test/core/es/personal/destroy_key_failure_test.exs` — сбой порта;
`test/core/es/event/codec_test.exs` — `CompileError` на `type: "core.subject"`; golden события —
`test/core/es/personal/event_compat_test.exs`.

## Подписчик того же приложения

Тело сообщения о событии агрегата своего приложения несёт ПДн-значения тем же `{"$pd": …}`, что
запись outbox. Подписчик на такой топик MUST разбирать его в `from_message:` функцией
`Core.Es.Event.Message.load(family, message)`: семейство событий `<Aggregate>.Event` и
`%Core.Mq.Message{}` → `Core.PubSub.decode_result(Es.Event.t())`. Свой `Jason.decode` +
`codec.load` MUST NOT: `{"$pd": "<строка>"}`, дошедший до `load`, — `:sealed_personal_value`
(`ns: :codec`), а апкастер видит шифротекст.

Шаги — `Jason.decode` тела, шаг расшифровки (все `$pd` сообщения одним вызовом `open`) и
`Core.Config.codec().load(family, wire)` с апкастом. Исходы ложатся в контракт подписчика
(`14-events-outbox.md`, «Идемпотентность потребителей»):

| Исход | Ответ | Подписчик |
|---|---|---|
| ключ субъекта уничтожен | `{:ok, event}` с `%Destroyed{}` на каждом ПДн-месте | `on_message` |
| сбой хранилища ключей | `{:error, %Error{kind: :app}}` | повтор |
| тело не JSON или tombstone — `:invalid_body` (`ns: :es`, `:domain`) | `{:reject, _}` | DLQ |
| значение не открылось — `:unreadable_personal_value` | `{:reject, _}` | DLQ |
| ошибка `load` — `:invalid_envelope`, `:unknown_event_type`, … | `{:reject, _}` | DLQ |
| исключение апкаста или `load` на конверте с расшифрованным `$pd` — `:upcast_raised` | `{:reject, _}` | DLQ |

Перечитывание `Core.Mq.Dlq.Reader` и возврат из `:failed` идут тем же `from_message` и правок не
требуют. Реакция на уничтоженное значение, перекладывание ПДн в свой агрегат и интеграционные
события — `deps/core/docs/rules/app/23-personal-data.md`, «Интеграция».

```elixir
# плохо — разбор мимо шага расшифровки: ПДн-поле приходит шифротекстом, load — :sealed_personal_value
from_message: fn message ->
  with {:ok, wire} <- Jason.decode(message.body),
    do: InCodec.load(Order.Event, wire)
end

# хорошо
from_message: &Core.Es.Event.Message.load(Order.Event, &1)
```

Проверяется: `test/core/es/event/message_test.exs` — открытое и уничтоженное значение на теле
записи outbox, апкаст, нечитаемое, сбой порта, `:upcast_raised` без значения, `:invalid_body`;
describe «from_message: подписчика» — повтор и DLQ на `Core.PubSub.MqSubscriberReliable`.

## Чек-лист: добавляю ПДн

1. Prim значения — `personal: true` («Разметка»).
2. ПДн-место — `personal: true` у Prim, поля, элемента `list:` или значения `map:` в декларации
   типа; вложенная сущность с ПДн получает места сама, непрозрачный тип — явный
   `personal: true/false` («ПДн-место»). `subject:` — только субъект места («Субъект ПДн-места»);
   разметка существующего поля, снятие и смена субъекта — `14-events-outbox.md`, «Совместимость
   событий».
3. Golden-фикстура тега — после расшифровки и заполненная, рядом — уничтоженный вариант
   `destroyed/<тег>.json` с `{"$pd": null}` на каждом ПДн-месте; тела обеих —
   `Core.Es.Personal.Test.fixtures/1` (`14-events-outbox.md`, «Golden-фикстуры»).
4. `evolve/2` принимает `%Destroyed{}` на каждом месте («Уничтоженное ПДн-значение»); тесты
   `evolve` и `decide/2` на событии из `Core.Es.Personal.Test.destroyed/2` — `19-testing.md`,
   «Event-sourced агрегат».
5. Тест `refute inspect(...) =~ value` — Prim объявлен в `lib` или `test/support`, не в тест-файле
   (`19-testing.md`, «Чувствительные данные»).
6. Каждая проекция с событием этого места в `events:` — событие уничтожения ключа в `events:` и
   чистка ПДн субъекта по нему или `personal: false`; таблица с ПДн хранит идентификатор субъекта,
   на `%Destroyed{}` пишется не ПДн (`22-projections.md`, «Персональные данные»); проверки —
   `use Core.Es.ProjectionCase` (`19-testing.md`, «Проекции»).
7. Уникальный ключ из этого значения — модуль ключа `personal: true` (`13-repos.md`, «Резервы
   ключей»), снятие его резерва — в usecase уничтожения, идентификатор из такого ключа — нет
   (`deps/core/docs/rules/app/23-personal-data.md`, «Usecase уничтожения», «Идентификатор
   субъекта»).

## Связанные правила

- Prim и его опции — `11-domain.md`
- Проекции и read-модель с ПДн — `22-projections.md`
- Чувствительные данные и `detail` — `12-errors.md`
- Вывод в логи и span'ы — `21-observability.md`
- Тест «значение не утекает в `inspect/1`» — `19-testing.md`
- Нормы приложения — `deps/core/docs/rules/app/23-personal-data.md`
