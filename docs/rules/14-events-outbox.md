# События и Outbox

- **Область.** `lib/core/es/**`, `lib/core/outbox/**`, `lib/core/pubsub/**`; у потребителя —
  `<Aggregate>.Event`, `<Aggregate>.Outbox`, подписчики и воркеры.
- **Читать перед.** Новым событием или правкой его wire-формата, изменением outbox (поллер,
  delivery, cleaner), разбором записей в `:failed` и сообщений в DLQ.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Domain events

Событие агрегата: `use Core.Es.Event` (см. `11-domain.md`) + вложенный `Payload` (или `nil`).

Dump/load события — только через фасад (`11-domain.md`, «Dump/load только через фасад»).
Неизвестный тег → `:unknown_event_type` (`ns: :es`): ошибку строит кодек агрегата, clause с этим
кодом в каталоге `<Aggregate>.Errors` MUST NOT. `Record.created_at` — `Outbox.CreatedAt` (usec)
из `DateTime.utc_now()`; `event.at` — только в конверте (`"at"`), не в `Record.created_at`.

Правила:

- Агрегат при мутациях **копит** `events` в struct; сам не пишет в event store и outbox.
- Flush — задача Repo: события и резервы ключей пишутся одной DB-транзакцией с записью агрегата
  на `dao` команды; outbox — на своём репозитории `Core.Config.outbox_repo/0`, при подменённом
  outbox-репозитории — своей транзакцией. Атомарность событий и резервов обязательна.
- Flush руками не пишется: его генерирует `use Core.Repo.Pg.StateStored` (state-stored, опции
  `event_codec:` и `outbox:`) или `use Core.Es.Aggregate.Repo.Pg` (event-sourced, опция
  `outbox:`; см. `13-repos.md`). Порядок шагов:
  `Core.Es.Operation.stamp` → `Outbox.from_events` → `Core.Es.Store.append` → резервы ключей
  (только event-sourced) → шифрование ПДн-значений записей → `Outbox.Repo.append`.
- Кодек событий агрегата — `use Core.Es.Event.Codec` (`family:` + `type:` + `tags:`, необязательный
  `upcasts:`; колбэк — только `upcast/2`); конверт, выбор типа по тегу, клаузы нагрузки и сборку
  события генерирует билдер, наружу кодек виден только через фасад. Формат нагрузки задаёт её
  спека (`use Core.Es.Event.Payload`, `use Core.Es.ValueChanged`), Prim или плагин её типа
  (`11-domain.md`, «Нагрузка по полям», «Нагрузка-Prim и `Es.ValueChanged`», «Нагрузка-сущность»).
  Проверяется: `CompileError` — `dump_payload/2` или `load_payload/3` в модуле кодека; тип
  нагрузки-сущности без плагина в фасаде.
- Кодек ссылается на семейство `family:` (`11-domain.md`, «Семейство событий
  (`Core.Es.Event.Family`)»): Prim агрегата и автора кодек берёт у семейства, опциями они не
  задаются. Событие из `tags:` MUST быть из семейства `family:`, а `codec:` семейства — этим
  кодеком.
  Проверяется: `CompileError` на строке `use` кодека — `событие <E> не из семейства <F>`,
  `семейство <F> объявляет codec: <C>, а не <кодек>`.
- `type:` у кодека событий — MUST: тип агрегата в формате тега. Проверяется на компиляции:
  кодек без `type:` и один `type:` у двух кодеков среди плагинов фасада — `CompileError`.
- Wire-тег уникален **внутри своего кодека**: дубль — `CompileError`. Квалификация тега именем
  агрегата и уникальность между агрегатами — `deps/core/docs/rules/app/14-events-outbox.md`,
  «Wire-тег события».
- Кодек событий MUST быть в `Codec.plugins()` — иначе фасад не знает ни события, ни его
  семейства.

Источники `:version_mismatch` из `<Aggregate>.Errors` у state-stored агрегата:

- `get` / `update` — версия строки не совпала с версией клиента или эталоном `Repo.Sc`;
- `Core.Es.Store.append` — версия потока занята конкурентной записью (unique
  `(aggregate_type, aggregate_id, aggregate_version)`) либо в потоке есть событие более поздней
  транзакции (страж `xid`); detail — `%{aggregate_id, expected, actual, source: :storage}`, модуль
  ошибки — `behaviour:` write-репозитория.

Отказ стража бывает ложным — транзакция получила `xid` раньше, чем закоммитился конкурент по тому
же потоку (`docs/adr/0008-shared-event-table-xid8-position.md`), — и отдельного кода у него нет:
и он, и занятая версия — отказ хранилища, `source: :storage`. Usecase MAY повторить команду
state-stored агрегата целиком — тем же `Core.Es.Transact.run/2` (`13-repos.md`, «Транзакция
команды (`Core.Es.Transact`)»): `get` заново сверит версию клиента. На строке агрегата
`optimistic_lock` не используется — `version` проверяется на чтении, а расходится он именно на
записи событий.

### Операция, сеанс инициатора и основание

Конверт события несёт три необязательных UUID — `operation_id`, `session_id`, `basis_id`
(термины — `CONTEXT.md`, «Операция», «Сеанс инициатора», «Основание»; решение — ADR-0081).

- Проставляет их одна функция — `Core.Es.Operation.stamp/2` — до `Outbox.from_events` и до
  `Core.Es.Store.append`, на каждом пути записи: репозиторий event-sourced агрегата, state-stored
  с событиями, уничтожение ключа субъекта. Новый путь записи MUST звать её там же: иначе запись
  outbox и строка хранилища разойдутся.
- Источник — `%Context{}`: `Core.Es.ContextKey.Operation`, `Core.Es.ContextKey.Session`,
  `Core.Es.ContextKey.Basis`. Значение из контекста имеет приоритет. Сеанс кладёт приложение
  (`deps/core/docs/rules/app/11-domain.md`, «Context»).
- Без операции в контексте библиотека создаёт UUID v7 на внешнюю транзакцию `DAO`
  (`Core.Helper.AfterCommit.get_or_put_in_transaction/2`): события нескольких агрегатов одной
  транзакции получают одну операцию, повтор `Core.Es.Transact` — новую, вне транзакции —
  операция на вызов. Наружу сгенерированный id не отдаётся; несколько транзакций одного действия —
  одна операция, только если usecase положил её в контекст.
- Основание кладёт шаг обработки `MqSubscriberReliable`: значение заголовка `operation_id`
  («Aggregate → Outbox.Record») становится `Core.Es.ContextKey.Basis` в контексте от
  `context_factory` до `on_message`, и события, записанные обработчиком, получают `basis_id`.
  Обработчику для этого ничего делать не нужно. Нет заголовка (внешний источник, старая
  запись outbox) — основания нет; нечитаемое значение — `warning` в лог и обработка без
  основания.

Проверяется: `test/core/es/operation_test.exs`; шаг подписчика —
`test/core/pubsub/mq_subscriber_reliable/step_test.exs`, describe «основание».

## Aggregate → Outbox.Record

Модуль `<Aggregate>.Outbox` целиком генерируется — руками только `@moduledoc` и опции:

```elixir
use Core.Es.Outbox,
  topic: "<topic>",
  family: Agg.Event
```

`topic` валидируется `Outbox.Topic` на этапе компиляции: опечатка — `CompileError`, а не ошибка
в рантайме на каждом событии. `family:` — семейство событий агрегата, то же, что у кодека; так же
объявляют `Outbox` event-sourced и state-stored агрегат. Необязательный `codec:` — фасад Codec
(по умолчанию `Core.Config.codec()`).

Проверяется: `CompileError` в `use` write-репозитория (`Repo.Pg.StateStored`,
`Es.Aggregate.Repo.Pg`) — `family:` `Outbox` не равно семейству кодека агрегата.

Агрегат, чьи события наружу не публикуются, модуля `<Aggregate>.Outbox` не заводит: его
write-репозиторий объявляет `outbox: :none` (`13-repos.md`).

API:

- `from_event/1` → `Result.t(Record.t())`
- `from_events/1` → `Result.t([Record.t()])`
- `topic/0` → `String.t()` — топик из `topic:`; его берёт подписчик
  (`deps/core/docs/rules/app/14-events-outbox.md`, «Топики и запись в очередь»)

Поля Record: topic / key (= aggregate id) / name (= event name) / payload (JSON-объект) / headers
(MQ-заголовки | `nil`) / lifecycle-поля (`status`, `attempts`, `locked_until`, `lease_id`, …).

`payload` — **только map**: колонка `payload` имеет тип `:map`, и list / binary / скаляр не дампятся
(падение на записи). Нужен не-JSON body — это отдельная колонка и отдельное решение, а не расширение
типа.

`Delivery.Mq`: body = `Jason.encode(payload)`. Headers — `Record.headers` как есть (`nil` → без
заголовков); delivery MUST NOT достраивать **прикладные** заголовки из `name` / `key` / payload.

Во что `Mq.Message` превращается на проводе, задаёт адаптер `Mq.Writer`, а не delivery —
`10-architecture.md`, «Wire-формат принадлежит адаптеру».

Заголовки задаёт продюсер записи. Для событий агрегата — `<Aggregate>.Outbox.from_event/1`: `name`
(= event name), `aggr_id` (= aggregate id), `event_id` и `operation_id` (= операция события), если
операция есть. По `operation_id` подписчик получает основание своей реакции.

Единственное исключение — **транспортный** `traceparent` (`Core.Otel.Messaging`):
он не несёт предметного смысла и обязан описывать то звено, в котором сообщение
реально появилось на проводе, а не то, что записало строку. Его ставит `Delivery.Mq`
при публикации, и он единственный заголовок, который delivery добавляет от себя;
`Delivery.to_message/1` при этом остаётся чистым преобразованием и заголовков
не трогает.

Wire-payload — конверт события целиком:

- `event_id`, `type`, `aggregate_id`, `aggregate_version`, `at`, `by`
- `operation_id`, `session_id`, `basis_id` — только непустые: у события без них wire прежний байт в
  байт, отсутствующий ключ читается как `nil` (ADR-0081). Писать их `null` MUST NOT
- плюс payload события (`payload`; у событий без нагрузки — `nil`)

ПДн-значение `from_event/1` отдаёт маркером `%Core.Es.Personal.Marker{}` на каждом ПДн-месте
нагрузки: функция чиста и не шифрует. Маркеры заменяет шифротекстом `{"$pd": …}` flush
write-репозитория в транзакции записи, после `Core.Es.Store.append` и резервов, до
`Outbox.Repo.append`; `Core.Outbox` и своя `outbox_repo` получают шифротекст и о ПДн не знают.
Запись с маркером мимо flush MUST NOT: она падает на маркере, а не пишет открытый текст.
Интеграционное событие — запись, которую собирает usecase, — не шифруется: ПДн-мест в нём нет
(`23-personal-data.md`, «Форма в хранении и доставке»).

Обе стороны формата — в `Core.Es.Event.Codec`: конверт собирает `dump/2` кодека агрегата
(его зовёт `<Aggregate>.Outbox` при постановке события в очередь), разбирает — `load/3`,
до которого подписчика доводит фасад по тегу. Разносить стороны формата по разным модулям
MUST NOT: переименованный ключ обнаружится не тестом, а подписчиком в проде. Транспорту,
который хранит поля врозь (event store — по колонкам), их отдаёт пара `to_fields/1` /
`from_fields/1`: строковые ключи конверта не покидают кодека.

Разбор **safe**: событие с типом, которого кодек больше не знает, становится доменной
ошибкой у подписчика (`:unknown_event_type`), а отсутствующее обязательное поле конверта —
`:invalid_envelope` (обе — `ns: :es`); сообщение из брокера переживает код, который его
писал, и уронить подписчика не вправе.

## Совместимость событий

Строки в event store живут вечно и читаются текущим кодом. Единственный источник wire-имён —
`tags:` кодека событий агрегата (`@tag_by_mod` в примерах); формат payload задаёт спека нагрузки
или плагин её типа.
Оттуда же его берут запись outbox и её заголовки (`Core.Es.Event.Codec.to_fields/1`).
Любое несовместимое изменение обнаружится не в тесте, а на проде — при чтении истории.

Версия схемы события — его тег; записанное событие старого тега приводится к текущей схеме
апкастом в кодеке агрегата при чтении (ADR-0010).

До первого релиза приложения записанных строк, которые нужно читать, нет: несовместимая правка
идёт на месте, без нового тега и апкаста, а golden-фикстура перегенерируется вместе с нагрузкой
(`deps/core/docs/rules/app/00-index.md`, «Первый релиз»).

| Изменение | Статус |
|---|---|
| новое событие (новый тег) | разрешено |
| новое **опциональное** поле нагрузки | разрешено, тег прежний; загрузка читает нагрузку без него |
| новое обязательное поле, переименование или удаление поля, смена типа значения | новый тег + апкаст со старого |
| переименование тега | новый тег + апкаст со старого, нагрузка как есть |
| удаление типа события | тег остаётся в `tags:`, писать перестают |
| ужесточение проверок Prim в нагрузке или заголовке | MUST NOT; новый Prim + новый тег |
| ослабление проверок Prim | разрешено |
| изменение записанных строк хранилища событий | MUST NOT; инструмента переписывания нет |
| `personal: true` на существующем поле | разрешено, тег прежний; записанные открытыми события остаются открытыми |
| снятие `personal: true` с поля | MUST NOT, в том числе новым тегом: `{"$pd": null}` на месте без разметки не грузится |
| смена субъекта ПДн-места | новый тег + апкаст; на прежнем теге MUST NOT |
| перенос ПДн с поля верхнего уровня на вложенные места | новый тег + апкаст: уничтоженный `{"$pd": null}` переносится на новые места |

- Тег остаётся в кодеке навсегда — в `tags:` или источником в `upcasts:`.
- Апкаст — `upcasts: %{"старый тег" => "новый тег"}` у `use Core.Es.Event.Codec` и колбэк
  `upcast(old_tag, envelope)`, отдающий нагрузку следующего тега. Цепочка идёт по шагам
  (v1 → v2 → v3), заголовок конверта колбэк только читает, ошибку формы нагрузки ловит её
  загрузка. Срабатывает только при загрузке по семейству
  (`InCodec.load(<Aggregate>.Event, _)`): `InCodec.load(Mod, _)` тег не читает и не апкастит.

Проверяется: `CompileError` в `use Core.Es.Event.Codec` — источник в `tags:`, цель ни в `tags:`,
ни источником, цикл в карте, непустые `upcasts:` без `upcast/2`.

```elixir
# плохо — старый тег удалён из кодека: записанные события перестают читаться
@tag_by_mod %{Event.Registered => "delivery.registered.v2"}

# плохо — история переписана миграцией вместо апкаста
execute("UPDATE delivery_events SET type = 'delivery.registered.v2' WHERE type = 'delivery.registered'")

# плохо — у Prim нагрузки `max_len: 255` → `100`: записанные длинные адреса перестают грузиться
use Core.Prim.String,
  name: "Адрес",
  max_len: 100

# хорошо — новый тег, старый — источник апкаста
@tag_by_mod %{Event.Registered => "delivery.registered.v2"}
@upcasts %{"delivery.registered" => "delivery.registered.v2"}

use Core.Es.Event.Codec,
  family: Event,
  type: "delivery",
  tags: @tag_by_mod,
  upcasts: @upcasts

@impl true
def upcast("delivery.registered", envelope) do
  payload = field(envelope, :payload)
  %{"address" => %{"line" => field(payload, :address)}}
end
```

### Golden-фикстуры

`test/support/fixtures/events/<тип агрегата>/<тег>.json` — снимок дампа каждого события.
Файлы **не перегенерируются**: это то, что уже лежит в проде, — у события с ПДн-местами
после расшифровки (ADR-0078): на каждом месте открытое wire-значение, ни ключа, ни `$pd`. Одна
фикстура покрывает строки тега, записанные открытыми до разметки места, и зашифрованные;
шифротекст `{"$pd": "<строка>"}` в фикстуре — провал с кодом `:sealed_personal_value`.

Исключение — собственный рабочий набор библиотеки `test/support/fixtures/events_sealed/**`: это не
golden-набор `Core.Es.EventCompatCase`, а фикстуры шага загрузки хранилища событий (расшифровка
`$pd`), поэтому запечатанный шифротекст в них — норма. `EventCompatCase` этот набор не читает и
`:sealed_personal_value` в своих golden-фикстурах отвергает по-прежнему.

Тест на агрегат (`use Core.Es.EventCompatCase`, `19-testing.md`) проверяет пять инвариантов:

1. у каждого тега из `Event.Codec.types/0` есть фикстура — новый тип не добавить,
   не зафиксировав формат;
2. каждая фикстура, кроме источников `upcasts:`, несёт в `type` тег из имени файла и грузится
   через `InCodec.load(<Aggregate>.Event, _)` — переименование тега или поля, удаление поля,
   смена типа значения и тег, удалённый из кодека, ломают тест;
3. у каждого источника `upcasts:` есть фикстура — записанный старый формат зафиксирован;
4. фикстура источника несёт его тег и грузится — апкаст доводит старый формат до текущей схемы;
5. персональный Prim (`personal: true`) в загруженной фикстуре текущего тега лежит только на
   ПДн-местах плана (`__es_personal__/0`) — на любой глубине: вложенная сущность, элемент `list:`,
   значение `map:`; personal-значение вне мест — утечка.

Пятый инвариант видит только заполненное: фикстура события с ПДн во вложенной сущности MUST
заполнять её и необязательные поля с ПДн.

Уничтоженный вариант — `<каталог фикстур>/destroyed/<тег>.json`: та же фикстура с `{"$pd": null}`
на каждом ПДн-месте, один на тег. У текущего тега с непустым `__es_personal__/0` он MUST:

- у текущего тега case проверяет тег в `type`, загрузку и `%Core.Es.Personal.Destroyed{}` на
  каждом месте плана;
- когда тег становится источником `upcasts:`, вариант остаётся и проверяет апкаст на
  `{"$pd": null}`: загрузку апкастом, без требования уничтоженного значения в результате —
  апкаст MAY удалить поле;
- вариант тега, которого нет в кодеке, или текущего тега без ПДн-мест — провал.

Тела обеих фикстур события отдаёт `Core.Es.Personal.Test.fixtures/1` — `%{open:, destroyed:}`,
дамп через фасад; файлы пишет автор. `Jason.encode!(InCodec.dump(event))` на событии с ПДн
падает на маркере (`23-personal-data.md`).

```elixir
# плохо — фикстура собрана руками из дампа: маркер ПДн-значения в JSON не кодируется
File.write!(path, Jason.encode!(InCodec.dump(event), pretty: true))

# хорошо — тела открытой фикстуры и уничтоженного варианта
%{open: open, destroyed: destroyed} = Core.Es.Personal.Test.fixtures(event)
File.write!("#{dir}/account.holder_set.json", Jason.encode!(open, pretty: true))
File.write!("#{dir}/destroyed/account.holder_set.json", Jason.encode!(destroyed, pretty: true))
```

Проверяется: `test/core/es/event_compat_case_test.exs` — функции проверок на сломанных фикстурах
`test/support/fixtures/events_broken`.

Полноту `evolve` проверяет сборка репозитория агрегата (`11-domain.md`, «Event-sourced»).
Фикстуры текущих тегов гоняет и `use Core.Es.ProjectionCase` — очистку `clear/0` проекции
(`19-testing.md`, «Проекции»).

Добавили событие — добавьте фикстуру (дамп реального события, не выдуманный JSON), а у события
с ПДн-местами — и уничтоженный вариант; разметили `personal: true` существующее поле — добавьте
уничтоженный вариант к прежней фикстуре.
Понадобилось несовместимое изменение — это новый тег и апкаст со старого, а не правка фикстуры:
фикстура старого тега остаётся под прежним именем и становится фикстурой источника.

## Outbox lifecycle

Статусы: `:new → :in_work → :published | :failed`; `:failed` — исчерпаны record-отказы
(`max_attempts`).

| Компонент | Назначение |
|---|---|
| `Poller` | reserve (под токеном аренды `lease_id`) → `publish_many` → save_results; один sequential publisher; drain после `:processed`; `:retry` / idle / error — adaptive backoff; `wake/1` после commit `append` (`nil` и отсутствующий процесс → `:ok`; coalesce `:wake` в mailbox) |
| `Delivery.Mq` | JSON body + `Record.headers` как есть; `publish_many` → `Writer.put_many` (stop-on-first-error). Возвращает `%Core.Outbox.Delivery.Failure{class, error}`: ошибка кодирования/неотправляемая запись (включая коды брокера `{:error_code, 2 \| 10}` — `CORRUPT_MESSAGE`, `MESSAGE_TOO_LARGE`) — `:record`, прочие отказы writer'а — `:transport`. Единственный Delivery: брокер подключается адаптером `Mq.Writer` (`Mq.Stream.Writer`, `Mq.Kafka.Writer`), не отдельным `Delivery.*`. Модуль реализации поллер берёт из опции `:delivery_module`; выводить его из `__struct__` handle MUST NOT — `Delivery.t()` структуры не требует |
| `Cleaner` | TTL published |

Очередь поднимает только готовое дерево `Core.Outbox.Supervisor`: соединение (если задано) → на
каждый поллер его writer-процесс (если есть) и сам поллер → `Cleaner`, `rest_for_one`, одно дерево
на ноду. Опции, проверки старта и `watch_list/1` — moduledoc дерева; решение — ADR-0045, ADR-0050.
`Poller.init/1`, не найдя своего имени в отметке дерева, отказывает `ArgumentError`: поллер вне
дерева не стартует.

Цели пробуждения после commit `append` (`Outbox.Repo.Pg`) — отметка, которую дерево пишет в
`:persistent_term` до подъёма детей: имена и фильтры топиков его поллеров, при `enabled: false` —
пусто. Будится каждый поллер, чей фильтр совпал с пачкой; нода без дерева не будит никого. Ключ
`config :core, Core.Outbox` библиотека не читает: опции дерева собирает приложение — где лежат
значения и из каких env приходят, `deps/core/docs/rules/app/14-events-outbox.md`, «Конфигурация».

Проверяется: `test/core/outbox/supervisor_test.exs`.

### Poller scheduling

Исход цикла — `:processed` (вся пачка опубликована) / `:retry` (хоть одна запись пачки
не опубликована) / `:idle` / `{:error, _}`.

- После `:processed` — немедленный следующий цикл (`schedule(0)`, drain очереди).
- После `:retry` — backoff **всегда**, в том числе при пришедшем во время цикла `:wake`:
  новые записи не делают публикуемой ту голову очереди, на которой цикл споткнулся.
- После `:idle` / ошибки цикла — backoff: `idle_min_ms`, ×2, …, cap = `poll_interval_ms`.
- Если во время цикла пришли `:wake` и результат `:idle` / error — `schedule(0)` (не полный
  backoff).
- Сброс backoff'а MUST делать `reschedule_after/2` по исходу цикла, а не `handle_info(:wake, …)`
  заранее: иначе непрерывный `append` при лежащем брокере держит интервал на минимуме.
- Входящие `:wake` coalesce'ятся (`flush_wakes` в начале/конце цикла) — mailbox не растёт
  пропорционально RPS `append`.
- `Outbox.Repo.append` регистрирует через `Helper.AfterCommit` вызов `Poller.wake/1` для поллеров
  из отметки дерева (после outermost commit; вне TX — сразу). Same-VM only; другие ноды — safety
  poll.
- `DAO` объявляется через `use Core.DAO`: `transact` / `transaction` обёрнуты в `AfterCommit.wrap`
  (depth / rollback-safe).

`retry` и `failed` в исходе цикла считаются по **записям пачки**, а не по повторам доставки:
при fail-stop сбойная запись встаёт в `:new` или `:failed` по классу и `max_attempts`
(`:transport` — всегда `:new` без роста `attempts`; `:record` — `:new`/`:failed`), а хвост
после неё — в `:new`. Читать как «не опубликовано в этом цикле». Те же измерения уходят
в метрику (README, «Имена метрик»).

`Delivery.publish_many/2` MUST возвращать `%Core.Outbox.Delivery.Failure{class, error}` с
индексом **внутри** пачки. Индекс за границей поллер трактует как провал с нулевого, класс
берёт из `%Failure{}` (legacy `%Error{}` — `:record`) и пишет `error` с `index=` и `size=`.
Досчитать такую пачку до конца нельзя: записи ушли бы в `published`, не побывав в брокере.

Окно до `:failed` считает только record-отказы: `max_attempts` × backoff. Его задаёт
тройка `idle_min_ms` / `poll_interval_ms` / `max_attempts`. `:transport`-отказ `attempts`
не расходует, поэтому окно MUST NOT рассчитываться на время рестарта брокера: очередь
стоит в backoff и продолжает доставку после восстановления, а затянувшийся отказ виден по
`OutboxOldestNewHigh`, не по `:failed`. Строки, накопившие `attempts` прежней общей
политикой (до обновления), могут исчерпать `max_attempts` на первом record-отказе —
миграции нет, первое окно после обновления короче.

Класс отказа виден в логе (`class=transport` / `class=record`) и в telemetry
`[:outbox, :delivery, :failure]` (`%{count: 1}`, metadata `%{class, topic}`); метрика —
`outbox_delivery_failures_total{class, topic}`.

Почему backoff общий для очереди, а не отложенный retry на запись, и таблица окон —
ADR-0002; разделение transport/record — ADR-0107.

### Порядок доставки

- Один Poller на топик-группу + один writer; concurrency > 1 запрещён (порядок публикации).
- Порядок publish = `order_by: [created_at, id]` при `fetch_and_reserve`.
- Ошибка на index `i` в батче — fail-stop: `0..i-1` published; `i` — по классу:
  `:transport` → `Record.requeue` (без роста `attempts`), `:record` → `record_failure`
  (`attempts` +1, `:new`/`:failed` по `max_attempts`); `i+1..` → `Record.requeue`
  (`:new`, без инкремента attempts, токен аренды сохраняется). Терминальный `:failed`
  головы разблокирует хвост следующему циклу.
- `Mq.Writer.put_many/2` / `Delivery.publish_many/2` — sequential publish в одном call.
  `Mq.Writer` класса не знает: его отказ становится `:transport`, кроме кодов
  неотправляемой записи (`:invalid_body`, `:invalid_key`, `:invalid_headers`,
  `:encode_failed`, Kafka `:kafka_publish_failed` с `detail: :empty_body` или
  `detail: {:error_code, code}` при `code in [2, 10]` — `CORRUPT_MESSAGE`,
  `MESSAGE_TOO_LARGE`; `:brod` отдаёт их атомами — брокер отвергает саму запись).

Генератор v7-id, которым пользуется `Core.Outbox.ID`, MUST возвращать строго возрастающие значения
в пределах ноды: каждый следующий вызов больше предыдущего, в том числе внутри одной миллисекунды и
после отката системных часов. Tiebreaker `id` действителен только при этом условии: тогда при
равном `created_at` порядок `id` — это порядок вставки, а генератор без счётчика внутри
миллисекунды даёт случайный порядок битов. Замена генератора MUST сохранить это условие.

`created_at` остаётся первичным ключом сортировки и ставится из wall clock. Откат NTP между
вставками с разными отметками инвертирует порядок независимо от монотонности `id` — остаточный
риск, принятый вместе с парой `(created_at, id)` (почему — ADR-0003). Монотонности между нодами
нет: генератор живёт в Erlang VM, поэтому порядок записей разных нод задаёт только `created_at`
с тем же риском часов.

`Outbox.Repo` API: `append`, `fetch_and_reserve`, `save_results`, `release`,
`delete_published_before` (возвращает `non_neg_integer()` — число удалённых), `requeue_failed`,
статистика для метрик (`queue_counts`, `oldest_age_seconds`, `expired_lock_count`).

`Cleaner` удаляет только `published`: записи `:failed` остаются до разбора оператором.
`requeue_failed/2` (его зовёт `mix outbox.requeue --all` / `--id <uuid>`, в релизе —
`Core.Outbox.Release.requeue/1`) переводит `:failed` → `:new`, обнуляет `attempts`, снимает аренду
и очищает `errors` — счётчик попыток стартует с нуля, и сохранённая история пронумеровалась бы
заново поверх старой. Порядок доставки для возвращённых записей не восстанавливается: сообщения,
шедшие за ними, уже опубликованы. Разбор записей в `:failed` —
`deps/core/docs/rules/app/14-events-outbox.md`, «Runbook: записи в `:failed`».

Переопубликация окна после восстановления базы — `Core.Outbox.Release.republish_since/2`: строки
`es_events` с `at` не раньше `since` у типов, чей outbox-модуль есть среди модулей приложения, в
порядке commit (`xid`, `number`) снова становятся записями `:new`, одной транзакцией. Запись из
колонок собирает тот же `Core.Es.Outbox.record/2`, что и `from_event/1`, без декодирования события:
шифротекст ПДн переносится как есть, `traceparent` нет. Второй сборщик записи события MUST NOT:
пересобранная запись разошлась бы с записанной. Порядок действий —
`deps/core/docs/rules/app/14-events-outbox.md`, «Runbook: восстановление базы».

Проверяется: `test/core/outbox/release_test.exs`, describe «republish_since».

### Запросы очереди — только по индексу

- `fetch_and_reserve` MUST брать кандидатов **двумя** индексными запросами (`:new` и
  просроченные `:in_work`) со своим `LIMIT` у каждого и сливать результаты. Один запрос
  с `OR` MUST NOT: `LIMIT` применяется после сортировки всего подходящего множества.
- Порядок при слиянии MUST задавать `DateTime.compare/2`. Термовое сравнение `%DateTime{}`
  идёт по ключам структуры (`:day` раньше `:month`) — 1 февраля оказалось бы «раньше»
  31 января. Tiebreaker — `id` (условие его действительности — «Порядок доставки»).
- `queue_counts/0` MUST считать только `:new` / `:in_work` / `:failed` — статусы, ограниченные
  по природе и покрытые частичными индексами. `:published` MUST NOT: он растёт неограниченно,
  и точный счёт по нему стоит скана всей таблицы на каждый опрос метрик.
- Новый запрос к `outbox`, идущий по таймеру или в цикле поллера, MUST ложиться на частичный
  индекс. Проверять `EXPLAIN (ANALYZE, BUFFERS)` на объёме, а не на пустой таблице: планы
  расходятся на три порядка только под данными.

Состав индексов — часть контракта таблицы: DDL лежит в `Core.Outbox.Migration`, миграция
потребителя делегирует ему (`deps/core/docs/rules/app/18-migrations.md`, «Таблицы библиотеки»).
Имена индексов контрактом не являются. Схема `outbox` меняется только аддитивно — новая
nullable-колонка, новый индекс `concurrently`; переименование и удаление колонок MUST NOT:
очередь несёт историческую нагрузку, а изменение DDL доходит до потребителя его собственной
миграцией по пункту `CHANGELOG.md`.

Почему так и чем платим — ADR-0003 (выборка пачки) и ADR-0005 (метрики очереди).

**Fencing аренды.** `fetch_and_reserve` выдаёт пачке общий `lease_id` и пишет его в строку;
`save_results` / `release` обновляют строки `UPDATE ... WHERE id IN (...) AND lease_id = ?`.
Перехваченная после истечения аренды запись и удалённая `Cleaner` строка не обновляются и
не воскресают (upsert здесь запрещён) — расхождение уходит в `warning`.

**Переходы записи** считает `Core.Outbox.Record` (`reserve` / `mark_published` /
`record_failure` / `requeue`); `Repo.Pg` сохраняет посчитанные `status`, `attempts`, `errors`,
`locked_until`, `lease_id`, `published_at`, `updated_at` и не повторяет арифметику в SQL.
`attempts` увеличивает только `record_failure` (record-отказ): резервация, transport-отказ,
`requeue` и падение процесса до `save_results` счётчик не меняют. `max_attempts` — предохранитель
неотправляемых записей, а не сбоев брокера или цикла. `lease_id` остаётся в строке и после
терминального перехода — им фехтуется запись результата; снимают токен только снятие
резервации (`release`) и `requeue_failed`. Исключение — неразобранная кодеком строка:
структуры для неё нет, и `:failed` она получает SQL-инкрементом.

**Порядок внутри пачки** — `order_by: [created_at, id]`: `created_at` ставится на каждое событие
отдельно и может совпасть в микросекунде, `id` (UUIDv7 от монотонного в пределах ноды генератора)
даёт tiebreaker — порядок вставки при условии MUST из «Порядок доставки». Часть ошибок —
`Error.app` + `raise Exc`. Persist `Record` в Schema — через фасад `Core.Config.codec()`
(плагин `Core.Outbox.Codec`). `append` чанкует `insert_all` (лимит параметров PostgreSQL
при больших batch).

### Единственность поллера

Гарантия порядка держится на одном поллере на топик-группу; как приложение обеспечивает это на
нодах и на старте — `deps/core/docs/rules/app/14-events-outbox.md`, «Единственность поллера».

Обе проверки старта — внутри `Core.Outbox.Supervisor.start_link/1`, публичных функций у них нет:

- единственность на кластере: включённое дерево (`enabled: true`) при заданной кластеризации
  (`cluster_query:`) отказывает `ArgumentError` с инструкцией; с `allow_cluster: true` стартует и
  пишет `warning`. `cluster_query` `nil`, `:ignore` и `""` — кластеризации нет. Значение
  передаётся опцией, а не читается из конфигурации: ключ кластеризации принадлежит приложению
  (`10-architecture.md`);
- непересечение фильтров: два поллера `pollers:` с пересекающимися фильтрами топиков —
  `ArgumentError`. Что считается пересечением — `@doc` у `Outbox.topics_overlap?/2`: два
  `{:except, _}` пересекаются всегда. Полнота разбиения на старте не проверяется: набор топиков в
  рантайме недоказуем (`Core.PubSub.OutboxPublisher`). Топик вне фильтров — ошибка конфигурации,
  её ловит алерт `OutboxOldestNewHigh` (ADR-0093).

Проверяется: `test/core/outbox/supervisor_test.exs`, `test/core/outbox/partition_test.exs`.

## Трассировка цепочки

Контекст OTel живёт в process dictionary: между записью строки и её публикацией —
цикл поллера в другом процессе, между публикацией и обработкой — брокер. Ни то, ни
другое контекст не переживает, поэтому он переносится заголовками (`Core.Otel`).

Имена и структура — по semantic conventions messaging (`Core.Otel.Messaging`):

| Звено | Span | Связь |
|---|---|---|
| `<Aggregate>.Outbox.from_event/1` | нет; `traceparent` изменяющего usecase кладётся в `Record.headers` | — |
| `Delivery`, на сообщение | `"create <topic>"`, `kind: :producer` | родитель — `traceparent` из `Record.headers` |
| `Delivery`, на пачку | `"send <topic>"` (или `"send"`), `kind: :producer` | `links` на create-спаны пачки |
| `MqSubscriberReliable` | `"process <topic>"`, `kind: :consumer` | родитель — `traceparent` из заголовков сообщения |

Send и create связаны **ссылками**, а не вложенностью: сообщения одной пачки приходят
из разных трейсов, и создание сообщения не происходит внутри его отправки. Спека
требует того же: «The 'Send' span SHOULD always link to the creation context that was
injected into a message».

Родитель обработчика — create-span своего сообщения, а не пачка: иначе трейс изменяющего
usecase обрывался бы на поллере, а сообщения одной пачки склеились бы в один трейс.

Имя span'а — `{операция} {назначение}`; у пачки из разных топиков назначения нет,
и остаётся `"send"`: топик в имени сделал бы его высококардинальным.

Span вокруг `Poller` MUST NOT: цикл поллера — периодический опрос БД, и его span
на каждом тике — шум, а не трейс. Работу покрывает батч-span в delivery.

## Идемпотентность потребителей

Доставка — **at-least-once** на каждом звене: outbox переотправляет батч после сбоя,
брокер передоставляет неподтверждённое. Значит, обработчик обязан переживать повтор. Как
приложение делает свои обработчики и фоновые задачи идемпотентными —
`deps/core/docs/rules/app/14-events-outbox.md`, «Идемпотентность потребителей».

- Проекция и реакция на событие с внешним эффектом — `22-projections.md`, «Read-модель».
- Исход обработчика `MqSubscriberReliable` (`PubSub.handler_result()`): `:ok` и
  `{:skip, reason}` коммитят offset; `{:error, _}`, ошибка `from_message` и исключение в
  обработчике — нет, сообщение приходит снова с растущим интервалом. Исключение не роняет
  подписчик: оно становится `{:error, _}` (`:handler_crashed`).
- Фильтр `filter:` (`Mq.Message.t() -> boolean()`) решает по сырому сообщению до
  `from_message`: `false` коммитит offset без декодирования тела и без span'а, исход цикла —
  `:filtered` (метка `result="filtered"` у `mq_subscriber_cycles_total`), отдельно от
  `{:skip, _}` обработчика, который считается `:processed`. Исключение в фильтре
  (`:handler_crashed`) и не-boolean (`:unexpected_handler_result`) — ошибка обработки: без commit,
  с общим счётом попыток и выходом в DLQ. Проверяется:
  `test/core/pubsub/mq_subscriber_reliable_test.exs`, describe «фильтр до разбора тела».
- «Ядовитое» сообщение (обработчик стабильно возвращает ошибку) MUST иметь выход:
  `MqSubscriberReliable` считает попытки, растит интервал до `retry_max_ms` и после
  `max_attempts` публикует сырое сообщение в DLQ-топик (`<topic>.dlq`, заголовки
  `x-dlq-source-topic` / `x-dlq-attempts` / `x-dlq-error`), коммитит offset и эмитит
  `[:mq, :subscriber, :dlq]` (алерт `MqSubscriberDlq` — `21-observability.md`, «Рекомендованные
  алерты»). Без настроенного `dlq_writer` сообщение не выбрасывается — повторы продолжаются, в
  лог идёт `error`.
- Отказ без повторов — `{:reject, %Error{}}` из `on_message` (`PubSub.handler_result()`) или
  `from_message` (`PubSub.decode_result/1`): сообщение уходит в DLQ на первой же попытке и
  коммитится, исход цикла — `:dlq`. Выброс по отказу отличим от исчерпания попыток: заголовок
  `x-dlq-reason` (`rejected` / `exhausted`), `reason` в metadata `[:mq, :subscriber, :dlq]` и
  метка `reason` у `mq_subscriber_dlq_total`, атрибут span'а `core.pubsub.dlq_reason`. Без
  `dlq_writer` отказ ведёт себя как исчерпание попыток без DLQ: `error` в лог, без commit.
  `{:reject, _}` не с `%Error{}` и иная форма из `from_message` — `:unexpected_handler_result`.
  Проверяется: `test/core/pubsub/mq_subscriber_reliable_test.exs`, describe «отказ без повторов».
- DLQ-writer подписчику передаётся опциями `dlq_writer` (модуль `Mq.Writer`) и `dlq_handle` (его
  handle) — только парой, одна без другой роняет старт `ArgumentError`; чей это writer и где он
  стоит в дереве — `deps/core/docs/rules/app/14-events-outbox.md`, «Подписчики». Проверяется:
  `test/core/pubsub/mq_subscriber_reliable_test.exs`, describe «опции старта».
- DLQ в Postgres — `Core.Mq.Dlq.Writer` в роли `dlq_writer`: сообщение становится строкой `dead`
  таблицы `mq_dlq` (`Core.Mq.Dlq.Migration`) с топиком источника, ключом, заголовками, телом,
  позицией источника (`Message.position`, `NULL` — адаптер её не отдал), причиной, ошибкой и
  временем; заголовки `x-dlq-*` ложатся в колонки. Оператор возвращает записи в обработку
  (`Core.Mq.Dlq.requeue/2`: все, по топику, по `id`) — `dead` → `requeued`; `Core.Mq.Dlq.Reader`
  отдаёт их подписчику с тем же обработчиком, что у исходного топика, а `commit` помечает запись
  `processed`, не удаляя. Tombstone, байтовый ключ, `key: nil` и значения заголовков не в UTF-8
  переживают выброс и перечитывание без искажения. Проверяется:
  `test/core/mq/dlq/round_trip_test.exs`.
- Дерево подписчиков с DLQ — `Core.PubSub.MqSubscriberReliable.Supervisor`: `:rest_for_one`,
  DLQ-writer (если задан), затем на каждый топик читатель и его подписчик с `subscribe: true`.
  Handle читателя и DLQ-writer'а — их `name:`; дерево само передаёт их подписчику, и опции
  `reader_module:`, `reader:`, `dlq_writer:`, `dlq_handle:`, `subscribe:` в опциях подписчика —
  `ArgumentError`. Тумблер `enabled:` и `watch_list/1` по опциям старта — как у
  `Core.Es.Projection.Supervisor` (`17-otp-concurrency.md`, «Дерево процессов»). Метку `component`
  метрик строит обязательная строка `component:` дерева и топик подписчика —
  `mq_reader:<component>:<топик>`, — а не имя процесса: перенос модуля компонента ряды метрик не
  рвёт; повтор топика в дереве — `ArgumentError`. `stream_readers/1` отдаёт stream-читателей
  дерева для `stream_readers:` плагина `Core.Mq.PromEx` с той же меткой, что у `mq_reader` в
  `watch_list/1`, `kafka_readers/1` — читателей Kafka для `kafka_readers:`.
  Проверяется: `test/core/pubsub/mq_subscriber_reliable/supervisor_test.exs`.

### Runbook: сообщения в DLQ

1. Алерт `MqSubscriberDlq` → топик и `dlq_topic` в метках.
2. Причина — в логе подписчика (`сообщение отправлено в DLQ после N попыток` или `сообщение
   отклонено и отправлено в DLQ`) и в заголовках `x-dlq-reason` / `x-dlq-error`
   самого сообщения. `rejected` — обработчик счёл сообщение необрабатываемым: чинятся данные или
   правило обработчика, а не транзиентный сбой.
3. Починить обработчик, затем переиграть содержимое DLQ-стрима в исходный топик
   (порядок относительно уже обработанных сообщений не восстанавливается). DLQ в Postgres —
   запрос к `mq_dlq` вместо чтения стрима и `mix mq.dlq.requeue` (`--all` / `--topic` / `--id`)
   вместо переигрывания; в релизе — `Core.Mq.Dlq.Release.requeue/2`. Возвращённое, которое не
   перечитывается, поднимает `MqDlqRequeuedStuck`.

## Связанные правила

- Es.Event / агрегаты / `Event.Codec` — `11-domain.md`
- OTP-процессы поллеров и читателей — `17-otp-concurrency.md`
- Flush в Repo (`Repo.Pg.StateStored`), хранилище событий (`Core.Es.Store`) — `13-repos.md`
- Кеш ReadRepo (инвалидация по событиям) — `deps/core/docs/rules/app/16-caching.md`
- Конфигурация, единственность поллера, runbook и идемпотентность приложения —
  `deps/core/docs/rules/app/14-events-outbox.md`
- Рекомендованные алерты очереди и подписчиков — `21-observability.md`
- Архитектура слоёв — `10-architecture.md`
