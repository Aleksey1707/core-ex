# Наблюдаемость

- **Область.** `lib/core/otel.ex`, `lib/core/otel/**`, `lib/core/telemetry.ex`,
  `lib/core/*/prom_ex.ex`, `lib/core/prom_ex/**`, `lib/core/web/critical_error.ex`,
  `lib/core/external.ex`.
- **Читать перед.** Новой метрикой, span'ом или атрибутом; правкой `Core.Otel` и словарей semconv;
  переносом контекста трассировки через асинхронный транспорт; алертом на подсистему библиотеки;
  правкой отчёта о критической ошибке; обёрткой вызова внешней системы.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Разделение труда

| Сигнал | Чем | Где живёт |
|---|---|---|
| Метрики | `:telemetry` + PromEx-плагины (`Core.*.PromEx`) | Prometheus |
| Трейсы | `opentelemetry_api` через `Core.Otel` | OTLP-коллектор потребителя |
| Логи | `Logger` в stdout + `Core.Otel.LogFilter` | агент-сборщик, связь по `trace_id` |
| Критические ошибки | `Core.Web.CriticalError` поверх SDK Sentry | служба учёта ошибок потребителя |

OTel-метрики библиотека **не** вводит: дублирование одного счётчика двумя системами
даёт два несходящихся числа и два места, где его надо чинить. Новый показатель —
это `:telemetry`-событие плюс строка в PromEx-плагине.

Метрики event sourcing собирает `Core.Es.PromEx`, рекомендованные алерты проекций —
`22-projections.md`, «Эксплуатация».

## Словарь событий кеша

| Событие | Measurement | Metadata | Эмиттер |
|---|---|---|---|
| `[:cache, :request]` | `%{count: 1}` | `%{cache: String.t(), result: :hit \| :miss \| :expired \| :store_error \| :cache_error}` | фасад `<ReadRepo>.Cached` |
| `[:cache, :invalidation]` | `%{count: 1}` | `%{cache: String.t(), result: :invalidated \| :cleared \| :broken_id}` | `Core.Cache.Invalidator` |

`cache` — метка `cache_name/0` фасада: та же строка в событиях обращений, инвалидаций и
провайдере размеров. Прямой вызов `invalidate/1` из usecase событие `[:cache, :invalidation]`
не эмитит: исход считает только инвалидатор. Оба события собирает `Core.Cache.PromEx` —
счётчики `requests_total` и `invalidations_total` с метками `cache` и `result`.

Выключенный подчинённым тумблером инвалидатор не эмитит `[:cache, :invalidation]`; исчезновение
серии — конфигурация, а не сбой, и кеш живёт на TTL (`deps/core/docs/rules/app/16-caching.md`,
«Конфигурация»). Исходы обращения `:expired` фасад не эмитит: Cachex не отличает истёкший ключ
от отсутствующего, и в `requests_total` его серии нет.

Логи в OTLP не уходят: экспортёр логов для BEAM не выпущен в hex (`otel_log_handler`
лежит в `opentelemetry_experimental` без экспортёра). Пока это так, логи остаются
текстом в stdout, а связь с трейсом даёт `trace_id` в metadata.

## Зависимость от OTel

`opentelemetry_api` — **обычная** зависимость, не optional: без SDK её вызовы no-op
(`otel_tracer_noop`), экспортёров и сетевых соединений она не тянет, и приём
`if Code.ensure_loaded?/1` (как у клиентов брокеров, `10-architecture.md`) здесь
не нужен. SDK (`opentelemetry`) и экспортёр (`opentelemetry_exporter`) подключает потребитель;
у библиотеки SDK — `only: :test`.

Любая правка `Core.Otel` MUST оставаться no-op без SDK: ветки «если трассировка
включена» в вызывающем коде запрещены — их роль исполняет сам no-op tracer.

## Разделение `Core.Otel` и словарей

`Core.Otel` — **предметно нейтральный** фасад: span'ы, контекст, пропагация через
carrier. Он не знает ни про MQ, ни про HTTP; атрибуты приходят готовой картой
(`attributes:`), их имена — забота вызывающего. Своего словаря атрибутов у него нет,
кроме `error.type` / `core.error.kind` у `record_error/1` и `error.type` у `record_exception/3` и
`record_failure/1`.

Словари живут отдельными модулями: `Core.Otel.Messaging` — операции обмена
сообщениями по semconv (`create` / `send` / `process`), `Core.Otel.Es` — event sourcing
(`project` — пачка проекции, `await` — ожидание проекции, `execute` — команда процесса
агрегата, атрибуты `core.es.*`), `Core.Otel.External` — внешний вызов (атрибуты
`core.external.*` и `peer.service`). Новая
предметная область (HTTP-клиент, кеш) — это новый `Core.Otel.<Область>`, а не ещё несколько
клоуз в фасаде.

Правила словаря:

- имена атрибутов — константы модуля-словаря; на call site их нет;
- набор операций выражается **сигнатурами функций**, а не маппингом ключей:
  опечатка обязана быть ошибкой компиляции, а не `FunctionClauseError` в проде
  внутри поллера или подписчика;
- в moduledoc — снимок конвенций и их статус. Messaging-конвенции ещё
  `Development`, и спека прямо требует не менять версию молча: правка имён —
  осознанный переход на новый снимок;
- **собственные** атрибуты (номер попытки, DLQ-топик) кладутся в `core.*`,
  а не в зарезервированное `messaging.*`.

Instrumentation scope по умолчанию — `:core`. Код потребителя, зовущий фасад
напрямую, передаёт `scope: <свой модуль>`, иначе его span'ы в бэкенде выглядят
как span'ы библиотеки.

## Аннотация `@span`

`Core.Otel.Span` — владелец аннотации `@span` над `def` и `defp` (ADR-0104). `use Core.Otel.Span`
ставит движок `Core.DefAnnotation`; `@span` оборачивает тело функции в `Core.Otel.span/3`.

```elixir
defmodule Project.Checkout.Submit do
  use Core.Otel.Span

  @span "checkout submit"
  def run(cmd, context), do: ...

  @span [kind: :client, attributes: %{"checkout.provider" => "acme"}]
  defp call_provider(payload), do: ...
end
```

- `@span "..."` — имя span'а как есть; `@span [...]` — keyword с `name`, `kind`, `attributes`;
  `@span []` — дефолт. Дефолтное имя — `<Модуль>.<функция>/<арность>`; явное имя SHOULD выбирать
  семантическое имя операции, а не техническое имя функции.
- `kind` по умолчанию `:internal`; допустимы `:internal`, `:producer`, `:consumer`,
  `:client`, `:server`.
- `scope` — модуль функции; переопределения нет. Без SDK аннотация — no-op.
- `attributes` — только статические, с бинарными ключами. Динамические значения —
  `Core.Otel.set_attributes/1` в теле. ПДн и секреты в атрибутах — MUST NOT
  («Персональные данные в выводе»).
- Исключение и `exit` записываются на span; `throw` — нет. `{:error, %Core.Error{kind: :app}}`
  записывается, доменный отказ (`kind: :domain`) и прочие результаты статус span'а не меняют.
  Результат функции не меняется.
- Автоматических атрибутов `code.*` и `links:` нет; вызов внешней системы аннотацией не
  оборачивается — для него есть `Core.External.call/4`.
- Аннотация — только над `def` и `defp`; `defmacro`, `defdelegate` и `defguard` — `CompileError`.
  `@doc` над `defp` Elixir отбрасывает с warning'ом: владелец его не требует, ставить его не нужно.

Проверяется: `test/core/otel/span_test.exs` — имя, kind, атрибуты, scope, вложенность, ошибки,
`defp` и отказы сборки.

## Где ставить span

Контекст трейса живёт в **process dictionary** вызывающего. Из этого следует всё остальное:

- Span ставится на **call site**, а не внутри процесса, вызванного `GenServer.call`:
  у `Stream.Writer` свой pdict, и span внутри него оказался бы корнем нового трейса.
  Поэтому span отправки открывает `Delivery.Mq`, а не writer.
- Порождённому процессу контекст передаётся **явно**: `ctx = Core.Otel.ctx()` в
  вызывающем, `Core.Otel.with_ctx(ctx, fun)` внутри `Task` / `spawn`.
- Через асинхронный транспорт (строка в БД, сообщение брокера) контекст переносится
  заголовками: `Core.Otel.inject/1` на записи, `Core.Otel.with_span_from/4` на чтении.
  Схема цепочки outbox — `14-events-outbox.md`.
- `with_span_from/4` восстанавливает прежний контекст процесса в `after`. Процесс,
  обрабатывающий поток чужих сообщений (подписчик), MUST NOT уносить контекст одного
  сообщения в обработку следующего.

Span на периодический опрос (тик поллера, цикл cleaner'а) — **MUST NOT**: это шум,
в котором тонет трейс запроса. Трассируется работа, а не расписание.

Пачка проекции MUST идти в корневом span'е `Core.Otel.Es.project/3` только когда у неё есть
работа — старт с начала истории или события после чекпоинта; холостая и заблокированная пачки —
то же расписание, span'а у них нет. Родителя у span'а нет: пачка несёт события разных команд.

Проверяется: `test/core/es/projection_test.exs`, describe «span».

Ожидание проекции MUST идти в span'е `Core.Otel.Es.await/5` на call site — в процессе
вызывающего, дочерним span'у usecase, а не корневым: ожидание — часть запроса, и его длительность
видна в трейсе рядом с записью. Span открывает сам `Projection.await/3` и `await/4`, у `await/4`
он несёт версию ожидаемого события; `:projection_timeout` и `:projection_rebuilding` отмечаются
`record_error/1`.

Проверяется: `test/core/es/projection/await_test.exs`, describe «span».

Команда процесса агрегата MUST идти в span'е `Core.Otel.Es.execute/4` на call site
`Agg.Process.execute` — в процессе вызывающего, дочерним span'у usecase, а не в процессе, который
исполняет команду: контекст трейса живёт в pdict вызывающего. Span открывает сам `execute`; режим
и число повторов — атрибуты, прикладная ошибка — `record_error/1`, доменный отказ статус span'а не
меняет. У восстановления агрегата (`get` / `get_decision` / `get_many` / `refresh` / `get_at` /
`get_many_at`) span'а нет; чтение по версии идёт теми же событиями `[:es, :aggregate, :load]` и
`[:es, :aggregate, :fold]` с меткой `op: :get_at` / `:get_many_at`.

Метаданные `result` события `[:es, :aggregate, :process, :execute]` — `:ok`,
`:version_mismatch`, `:error`, `:timeout` и `:exit`. Истёкший дедлайн — `:error` с ответом
`%Error{code: :deadline_exceeded}`; `:timeout` — `GenServer.call` не дождался процесса за дедлайн
плюс запас 1 000 мс (недоступность процесса, а не дедлайн); `:exit` остаётся только за смертью
процесса и exit вызывающему. Измерения `queue` и `retries` у вызова без ответа — 0, у просрочки в
очереди — настоящие: она отвечает с измеренным ожиданием, а не дропом.

Проверяется: `test/core/es/aggregate/process_test.exs`, describe «span» и «дедлайн».

Внешний вызов (платёжный шлюз, касса, служба доставки, SMS) MUST идти в span'е
`<system> <operation>` вида `:client` на call site — в процессе вызывающего, дочерним span'у
usecase; ставит его `Core.External.call/4`. Когда адаптер приложения зовёт обёртку —
`deps/core/docs/rules/app/21-observability.md`, «Внешние вызовы». Обёртка ставит span словаря
`Core.Otel.External`, `:telemetry.span/3` `[:external, :call]` и метрики `Core.External.PromEx`
(`external_call_duration_milliseconds`, `external_call_total` по `system`, `operation`, `outcome`);
результат вызова она не меняет. Исход определяет классификатор вызывающего (`outcome:`):

| Исход | Когда | Статус span'а |
|---|---|---|
| `ok` | система выполнила вызов | не ставится |
| `timeout` | ответа нет за отведённое время | `:error`, `error.type` = `timeout` |
| `down` | система недоступна: нет соединения, ответ 5xx | `:error`, `error.type` = `down` |
| `rejected` | система ответила отказом по существу | не ставится: отказ — исход, а не сбой |
| `exception` | исключение, `exit` или `throw` в вызове; ставит обёртка и поднимает его заново | `:error`, `error.type` = модуль исключения, у `exit` / `throw` — имя вида |

- Текст исключения в span MUST NOT: адаптер держит в нём запрос, а в запросе — секреты и ПДн
  («Атрибуты»). `record_exception/3` ставит только тип.
- Повторов и circuit breaker обёртка MUST NOT делать: каждая попытка — свой вызов со своим исходом.

Проверяется: `test/core/external_test.exs` — span, статус и telemetry по каждому исходу,
исключение и `exit`, результат без изменений; `test/core/external/prom_ex_test.exs` — описание
метрик.

У вызова порта хранилища ключей (`Core.Es.Personal`) и у уничтожения ключа субъекта span'а нет,
словаря `Core.Otel.Personal` нет: длительность и исход вызова по операции считает
`Core.Es.PromEx` (`personal.call.*`). Своя реализация порта с внешним KMS MAY открыть свой span на
сетевом вызове; его атрибуты — «Персональные данные в выводе».

Контекст трейса в `es_events` MUST NOT храниться: хранилище вечное, baggage пропагатора лёг бы в
него навсегда, а пересборка ссылалась бы на истёкшие трейсы. Обработку события с командой
связывает `event_id` — атрибут `core.es.event.id` на отказе пачки.

```elixir
# плохо — контекст трейса команды в нагрузке события: переживёт трейс и уйдёт в пересборку
payload = %{"name" => name, "traceparent" => Otel.inject(%{})["traceparent"]}

# хорошо — событие без контекста трейса: связь с командой — его event_id
payload = %{"name" => name}
```

## Атрибуты

- Чувствительные данные в атрибутах — **MUST NOT** (тот же запрет, что для логов,
  `12-errors.md`): span уходит во внешний коллектор целиком.
- Ошибка отмечается `Core.Otel.record_error/1`: `error.type` = `ns/code`,
  `core.error.kind`, статус `:error` с `Error.format_chain/1`. Причину отдельным
  атрибутом не дублировать — она уже в сообщении статуса.
- Атрибут, значение которого неизвестно, **не ставится** вовсе: `nil` в атрибутах —
  это `nil` в бэкенде, а не отсутствие. Так же и с `messaging.system`: адаптер знает
  клиента, а не брокера за ним, поэтому система приходит опцией и дефолта не имеет.
- Ошибка наблюдаемости MUST NOT ронять работу: фасад тотален по значениям
  (невалидные атрибуты и ссылки отбрасывает сам `opentelemetry_api`), а span вне
  контекста — no-op, а не исключение.

## Логи

Формат сообщений и уровни не меняются от того, что появился трейс, — см.
«Логирование» в `20-agreements.md`. `trace_id` / `span_id` приходят из metadata
(`Core.Otel.LogFilter`), а не интерполируются в текст.

Фильтр регистрирует потребитель:

```elixir
:logger.add_primary_filter(:otel_trace, {&Core.Otel.LogFilter.filter/2, []})
config :logger, :default_formatter, metadata: [:request_id, :trace_id, :span_id]
```

Собственная metadata `opentelemetry_api` (`otel_trace_id`) для этого не годится:
она пишется при смене контекста и остаётся в процессе после закрытия span'а, а
фильтр читает контекст на момент записи.

## Baggage

Пропагаторы выбирает потребитель (`config :opentelemetry, text_map_propagators:`);
по умолчанию SDK ставит `[:trace_context, :baggage]`. Тогда вместе с трейсом в
строку outbox и в сообщение брокера уйдёт и baggage — со всем, что в него положили
выше по стеку. Если baggage не должен покидать процесс, потребитель сужает список
до `[:trace_context]`. Библиотека выбор не навязывает: `Core.Otel.inject/1` работает
через настроенный пропагатор, а не через захардкоженный `traceparent`.

## Отчёт о критической ошибке

`Core.Web.CriticalError.report(reason, stacktrace)` записывает критическую ошибку API в службу учёта
ошибок и возвращает идентификатор ошибки — `event_id` события этого вызова — либо `nil`, если записи
нет (пустой DSN, событие отброшено SDK). Отказ после постановки в очередь отправки (лимит частоты
службы, сетевой сбой) идентификатор не отменяет. Идентификатор кладёт в обёртку 500 маппер ответа
(опция `error_id:`, ADR-0071).

| Причина | Событие |
|---|---|
| исключение | исключение со stacktrace |
| `%Error{}` | сообщение «Прикладная ошибка API: <текст>», fingerprint `"<ns>/<code>"`, `inspect/1` ошибки в `extra` |
| прочий term | сообщение «Необработанная ошибка API», `inspect/1` причины в `extra` |

- Звать MUST только на ответ 500: `FallbackController` потребителя на уровне `:error` из
  `Core.Web.ErrorMapper.map/2` и `ErrorJSON` на статусе 500. Доменный отказ, 401, 422, прочие 5xx и
  `Logger.error` подсистем библиотеки (outbox `:failed`, DLQ, сбой шага подписчика) в службу
  MUST NOT уходить: у них есть алерты PromEx и runbook.
- Отправка MUST быть асинхронной (`result: :none`): недоступная служба не задерживает ответ.
- Идентификатор MUST браться из события этого вызова, собранного до отправки;
  `Sentry.get_last_event_id_and_source/0` — MUST NOT: в keep-alive процессе он вернёт id прошлого
  запроса.
- Секрет и ПДн в доп. данных скрывает `Inspect` Prim с `sensitive: true` или `personal: true`
  (`12-errors.md`), как и в логах.
- Модуль собирается только при `:sentry` у приложения (`10-architecture.md`, «Служба учёта ошибок»);
  конфигурация SDK и подключение у потребителя — `deps/core/docs/rules/app/21-observability.md`.

`contexts.trace` события SDK заполняет из текущего OTel-спана сам, только если при сборке `:sentry`
у приложения есть `opentelemetry` ≥ 1.5, `opentelemetry_api` ≥ 1.4, `opentelemetry_exporter` ≥ 1.0 и
`opentelemetry_semantic_conventions` ≥ 1.27; иначе связь с трейсом — по времени и логам.

Проверяется: `test/core/web/critical_error_test.exs` — форма события, идентификатор в событии и в
отправленном конверте, `nil` без записи, скрытие `sensitive`.

## Персональные данные в выводе

Библиотека не выводит ПДн-значение в своей форме ни в лог, ни в span, ни в `%Error{}.detail`, ни в
отчёт о падении, ни в событие службы учёта ошибок. Своя форма — Prim с `personal: true`, ПДн-место
декларации (плейсхолдер `%Core.Es.Personal.Hidden{}`) и маркер ПДн-значения; что скрыто у каждой —
`23-personal-data.md`, «Разметка» и «ПДн-место».

`%Error{}`, состояние процесса и аргументы, напечатанные через `inspect/1`, значения не несут.

Wire-карта между расшифровкой и `load` несёт ПДн открытыми строками, вне Prim. Исключение апкаста
или `load` на строке, где расшифрован хоть один `$pd`, `Core.Es.Store` заменяет ошибкой
`:upcast_raised` (`ns: :es`, `:app`): в `detail` — `event_id`, модуль исключения, модуль верхнего
кадра и стек без аргументов кадров; текста исключения нет. Свёртка поднимает её `Core.Exc`,
страница потока отдаёт `{:error, _}`, пачка проекции уходит в повтор. Воспроизведение — по
`event_id` и golden-фикстуре. Строки без `$pd` падают как раньше.

Отчёт о падении и `:sys.get_status/1` процесса на id агрегата с ПДн в событиях идут через
`format_status/1` `Core.Es.Aggregate.Process.Server`: вместо состояния — тип, `aggregate_id` и
версия, вместо последнего сообщения — модуль команды. Состояние и команда несут ПДн, в том числе
вне Prim. Процесс агрегата без ПДн печатается как любой `GenServer`.

`reason` и стек `format_status/1` не трогает: аргументы верхнего кадра исключения в `decide` /
`evolve` (команда, состояние) печатают отчёт процесса, отчёт супервизора и exit вызывающего, и
замена `reason` в `format_status/1` их не скрыла бы. ПДн в них скрывает только `Inspect` Prim с
`personal: true`.

- Граница гарантии — извлечённое значение (`Prim.value/1`, строка в `raise`, аргумент кадра
  стека): его библиотека не скрывает, норма — `deps/core/docs/rules/app/23-personal-data.md`,
  «Вывод».
- Атрибут span'а с ПДн-значением MUST NOT — тот же запрет, что для чувствительных данных
  («Атрибуты»).

```elixir
# плохо — значение извлечено и ушло в атрибут: span уходит во внешний коллектор целиком
Core.Otel.set_attributes(%{"client.phone" => Phone.value(phone)})

# хорошо — идентификатор вместо значения
Core.Otel.set_attributes(%{"client.id" => InCodec.dump(client.id)})
```

Проверяется: `test/core/prim/personal_test.exs` — `refute inspect(...) =~` для Prim и `detail`
отказа; `test/core/es/event/codec_personal_test.exs` — `inspect/1` нагрузки и маркера, `detail`
ошибки `load` под ПДн-местом, `Jason.Encoder` маркера;
`test/core/es/aggregate/process/server_test.exs`, describe «format_status/1», и
`test/core/es/aggregate/process_test.exs`, тест «raise в decide — исключение, записи нет,
следующая команда работает» — отчёт о падении и `:sys.get_status/1` процесса агрегата с ПДн;
`test/core/es/personal/events_test.exs`, describe «счёт: исключение загрузки» — `:upcast_raised`.

## Тесты

- Экспортёр span'ов глобален: тест, вызывающий `Core.OtelFixture.attach/0`, —
  `async: false` (`19-testing.md`).
- Событие службы учёта ошибок проверяется тестовым режимом SDK (`config :sentry, test_mode: true`,
  `Sentry.Test.setup_sentry/1`), а не заглушкой: он держит конфигурацию и пойманные события на тест,
  и тест MAY быть `async: true`, если дедупликация SDK выключена (`dedup_events: false`) — её
  таблица общая на VM.
- Связность цепочки проверяется сквозным тестом (`test/core/otel_chain_test.exs`):
  один `trace_id` от изменяющего usecase до обработчика сообщения, без живого брокера.
- Утверждать MUST по родителю (`parent_span_id`) и ссылкам (`links`), а не только
  по совпадению `trace_id`: общий трейс проходит и там, где звено потеряло родителя.

## Рекомендованные алерты

Метрики подсистем отдают плагины `Core.*.PromEx`, имена — с префиксом PromEx
`project_prom_ex_<плагин>_` (`PromEx.metric_prefix/2`, если плагину не задан `metric_prefix:`).
Приложение, поднимающее подсистему, SHOULD заводить её алерты по таблице; `<порог>` и `for:`
выбирает само. Алерты проекций — `22-projections.md`, «Эксплуатация».

| Алерт | PromQL | Смысл |
|---|---|---|
| `OutboxQueueFailedGrowing` | `max(project_prom_ex_outbox_queue_count{status="failed"}) > 0`, `for: <порог>` | записи в `:failed` ждут оператора: `Cleaner` их не удаляет |
| `OutboxFailedDelivery` | `sum(increase(project_prom_ex_outbox_delivery_total{outcome="failed"}[5m])) > 0 or sum(project_prom_ex_outbox_delivery_total{outcome="failed"} unless last_over_time(project_prom_ex_outbox_delivery_total{outcome="failed"}[5m] offset 5m)) > 0` | запись получила record-отказ (неотправляемая нагрузка/ключ/заголовки) и исчерпала `max_attempts`, ушла в `:failed`; transport-отказы сюда не входят |
| `OutboxOldestNewHigh` | `max(project_prom_ex_outbox_queue_oldest_age_seconds) > <порог>`, `for: <порог>` | очередь не разгребается: поллер не запущен, топик вне фильтров поллеров, брокер недоступен (затянувшийся transport-отказ, `attempts` при этом не растёт) или голова очереди раз за разом уходит в backoff |
| `OutboxExpiredLocks` | `max(project_prom_ex_outbox_queue_expired_locks_count) > 0`, `for: <порог>` | аренда `:in_work` истекла: поллер остановлен посреди пачки или цикл дольше `lock_duration` |
| `MqPublishErrors` | `sum by (topic) (increase(project_prom_ex_mq_publish_total{result!="ok"}[5m])) > 0 or sum by (topic) (project_prom_ex_mq_publish_total{result!="ok"} unless last_over_time(project_prom_ex_mq_publish_total{result!="ok"}[5m] offset 5m)) > 0` | публикация в RabbitMQ Stream отказала или не подтверждена брокером; у Kafka — то же условие по `project_prom_ex_mq_kafka_publish_total{result="error"}` |
| `MqDecodeDrops` | `sum by (topic) (increase(project_prom_ex_mq_decode_drop_total[5m])) > 0 or sum by (topic) (project_prom_ex_mq_decode_drop_total unless last_over_time(project_prom_ex_mq_decode_drop_total[5m] offset 5m)) > 0` | reader пропустил запись без обработки: конверт не разобран, в конверте чужой топик или чанк с sub-entry batching; у Kafka — то же условие по `project_prom_ex_mq_kafka_decode_drop_total`: запись не принимает `Mq.Message` |
| `MqSubscriberDlq` | `sum by (topic, dlq_topic) (increase(project_prom_ex_mq_subscriber_dlq_total[5m])) > 0 or sum by (topic, dlq_topic) (project_prom_ex_mq_subscriber_dlq_total unless last_over_time(project_prom_ex_mq_subscriber_dlq_total[5m] offset 5m)) > 0` | подписчик отправил «ядовитое» сообщение в DLQ; метка `reason`: `rejected` — отказ обработчика, `exhausted` — исчерпание попыток (`14-events-outbox.md`, «Runbook: сообщения в DLQ») |
| `MqDlqRequeuedStuck` | `max by (subscriber, topic) (project_prom_ex_mq_dlq_count{status="requeued"}) > 0`, `for: <порог>` | записи DLQ в Postgres возвращены оператором, но не перечитываются: подписчика над `Core.Mq.Dlq.Reader` этого топика нет на ноде или обработчик раз за разом отвечает `{:error, _}` (`14-events-outbox.md`, «Runbook: сообщения в DLQ») |
| `MqStreamReaderPendingOld` | `max by (component, topic) (project_prom_ex_mq_reader_pending_age_seconds) > <порог>`, `for: <порог>` | сообщение Stream прочитано, но не подтверждено дольше порога: обработчик раз за разом отвечает `{:error, _}` или подписчик отстал на столько же; на тихом топике `pending` пуст и gauge — 0 |
| `MqKafkaReaderLagging` | `max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_seconds) > <порог> and on (component, topic, partition) max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_messages) > 0`, `for: <порог>` | чтение Kafka отстаёт от записи: подписчик не успевает или повторяет сообщение, которое держит весь топик (head-of-line) |
| `MqKafkaReaderBacklog` | `max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_messages) > <порог>`, `for: <порог>` | непрочитанных сообщений в партиции больше порога |
| `MqKafkaReaderNoLease` | `max by (component, topic) (project_prom_ex_mq_kafka_reader_lease) == 0`, `for: <порог>` | топик не читает ни одна нода с читателем: аренда не берётся, а нули `lag_*` у нод без аренды отставания не покажут |
| `MqKafkaOffsetReset` | `sum by (topic) (increase(project_prom_ex_mq_kafka_offset_reset_total[5m])) > 0 or sum by (topic) (project_prom_ex_mq_kafka_offset_reset_total unless last_over_time(project_prom_ex_mq_kafka_offset_reset_total[5m] offset 5m)) > 0` | смещение вне лога, партиция перечитана с начала: подписчик увидит повторы, а записи между зафиксированным смещением и началом лога потеряны (retention, пересоздание топика) |
| `MqKafkaReadErrors` | `sum by (topic, reason) (increase(project_prom_ex_mq_kafka_read_errors_total[5m])) > 0`, `for: <порог>` | чтение Kafka отказывает: `subscribe` — подписка на партиции (неизвестный топик, клиент, метаданные), `consumer_down` — падает консьюмер партиции, `lease` — аренда не продлевается |
| `MqKafkaCommitErrors` | `sum by (topic) (increase(project_prom_ex_mq_kafka_commit_errors_total{reason="failed"}[5m])) > 0`, `for: <порог>` | смещение не записывается, подписчик повторяет сообщение; `reason="lease_lost"` — переход аренды, алерта на него нет |
| `ExternalCallFailing` | `sum by (system, operation) (rate(project_prom_ex_external_call_total{outcome!="ok"}[5m])) / sum by (system, operation) (rate(project_prom_ex_external_call_total[5m])) > <порог>`, `for: <порог>` | доля внешних вызовов с исходом не `ok` за 5 минут выше порога: система тормозит (`timeout`), недоступна (`down`), массово отказывает по существу (`rejected`) или адаптер падает (`exception`) |
| `ExternalCallSlow` | `histogram_quantile(0.95, sum by (system, operation, le) (rate(project_prom_ex_external_call_duration_milliseconds_bucket[5m]))) > <порог>`, `for: <порог>` | p95 длительности внешнего вызова выше порога: система отвечает, но медленно |
| `WorkerDown` | `project_prom_ex_workers_up == 0`, `for: <порог>` | процесса из `watch:` нет на ноде; имя `{:global, _}` / `{:via, _, _}`, разрешённое в pid другой ноды, даёт `up` 1 — такой процесс алерт ловит, только когда его нет в кластере |
| `WorkerMailboxHigh` | `project_prom_ex_workers_message_queue_len > <порог>`, `for: <порог>` | mailbox процесса растёт быстрее, чем он обрабатывает сообщения (`17-otp-concurrency.md`, «Mailbox и backpressure») |
| `CacheUnavailable` | `sum by (cache) (increase(project_prom_ex_cache_requests_total{result="cache_error"}[5m])) > 0 or sum by (cache) (project_prom_ex_cache_requests_total{result="cache_error"} unless last_over_time(project_prom_ex_cache_requests_total{result="cache_error"}[5m] offset 5m)) > 0` | процесс кеша недоступен, чтение идёт мимо кеша в store |
| `CacheStoreErrors` | `sum by (cache) (increase(project_prom_ex_cache_requests_total{result="store_error"}[5m])) > 0 or sum by (cache) (project_prom_ex_cache_requests_total{result="store_error"} unless last_over_time(project_prom_ex_cache_requests_total{result="store_error"}[5m] offset 5m)) > 0` | отказывает store за кешем, а не кеш: сброс кеша не поможет |
| `CacheBrokenInvalidationId` | `sum by (cache) (increase(project_prom_ex_cache_invalidations_total{result="broken_id"}[5m])) > 0 or sum by (cache) (project_prom_ex_cache_invalidations_total{result="broken_id"} unless last_over_time(project_prom_ex_cache_invalidations_total{result="broken_id"}[5m] offset 5m)) > 0` | инвалидатор получил запись outbox без разбираемого `aggr_id`: при `on_invalid_id: :invalidate_all` кеш сброшен целиком, при `:skip` запись могла остаться устаревшей до TTL (`deps/core/docs/rules/app/16-caching.md`, «Инвалидатор») |
| `PromExCollectFailing` | `sum by (instance, collector) (increase({__name__=~"project_prom_ex_.+_collect_errors_total"}[5m])) > 0`, `for: <порог>` | сбор polling-группы `collector` отказывает (`Core.PromEx.Safe`): её gauge'и застыли на последнем значении, и алерты на них недостоверны |
| `EsKeyReservationUnresolved` | `sum by (scope) (increase(project_prom_ex_es_key_reservation_total{result="unresolved"}[5m])) > 0 or sum by (scope) (project_prom_ex_es_key_reservation_total{result="unresolved"} unless last_over_time(project_prom_ex_es_key_reservation_total{result="unresolved"}[5m] offset 5m)) > 0` | резерв ключа области `scope` не разрешился после повтора (`:reservation_unresolved`): конкурентная запись в области сверх ожидаемой (`13-repos.md`, «Резервы ключей») |
| `EsPersonalUnreadable` | `sum(increase(project_prom_ex_es_personal_open_total{outcome="unreadable"}[5m])) > 0 or sum(project_prom_ex_es_personal_open_total{outcome="unreadable"} unless last_over_time(project_prom_ex_es_personal_open_total{outcome="unreadable"}[5m] offset 5m)) > 0` | ПДн-значение не открылось, событие нечитаемо (`:unreadable_personal_value`): потеряно хранилище ключей, база восстановлена из старой копии без поздних ключей или KEK не тот, которым обёрнуты ключи. Уничтожение так не выглядит — уничтоженное значение идёт в `outcome="destroyed"` |
| `EsKeyStoreErrors` | `sum by (op) (increase(project_prom_ex_es_personal_call_total{result="error"}[5m])) > 0 or sum by (op) (project_prom_ex_es_personal_call_total{result="error"} unless last_over_time(project_prom_ex_es_personal_call_total{result="error"}[5m] offset 5m)) > 0` | хранилище ключей отказало на всю пачку операции `op` (`seal` / `open` / `index` / `destroy`): база ключей недоступна (`:unavailable`) или отказывает KMS своей реализации, версии KEK строки нет в `keks:` (`:kek_unknown`), ключ не создан после перечитывания (`:key_unresolved`) (`23-personal-data.md`, «Встроенная реализация») |

- Условие MUST брать имя метрики с префиксом PromEx: серии без префикса не существует, и алерт
  на неё молчит всегда, не выдавая ошибки.
- Gauge очереди outbox (`queue_count`, `queue_oldest_age_seconds`, `queue_expired_locks_count`)
  и DLQ в Postgres (`mq_dlq_count`) каждая нода считает по одной таблице: агрегировать SHOULD
  через `max`, а не `sum` — сумма умножила бы значение на число нод.
- Класс отказа доставки outbox виден по `outbox_delivery_failures_total{class, topic}`:
  счётчик считает сбойную голову пачки, `class` — `transport` / `record`. Имена
  `outbox_delivery_total{outcome, topic}` и `outbox_poller_failed_total{result}` не менялись,
  но их смысл сузился: `outcome="failed"` — record-терминал, а затянувшийся transport-отказ
  ловится `OutboxOldestNewHigh`, не `failed`.
- `WorkerDown` верен, только пока в `watch:` нет элементов выключенного поддерева
  (`17-otp-concurrency.md`, «Дерево процессов»).
- `PromExCollectFailing` SHOULD нести `for:`: единичный отказ опроса (таймаут пула на пике)
  gauge'и не портит — следующий цикл их обновит; недостоверны они, только пока сбор отказывает
  подряд.
- `ExternalCallFailing` и `ExternalCallSlow`: пороги — по системе, у каждой своя норма отказов и
  задержки; `<порог>` длительности — в миллисекундах. Доля без вызовов в окне не вычисляется, и
  алерт молчит: недоступность системы, которую не зовут, этими алертами не видна.
- `EsKeyReservationUnresolved`: засеять серию нулём некому — у резервов нет процесса-владельца.
  Отказ `:taken` — доменный исход, алерта на него нет.
- Метрики хранилища ключей (`es_personal_call_*`, `es_personal_open_total`) метку с
  идентификатором субъекта, ключа или агрегата MUST NOT нести: кардинальность растёт с числом
  субъектов, а идентификатор субъекта в серии Prometheus связывает метрику с человеком и
  переживает уничтожение его ключа. Конкретное событие ищется по `event_id` в `detail` ошибки, а
  не по метке.
- `EsPersonalUnreadable` и `EsKeyStoreErrors`: засеять серию нулём некому — у вызовов порта нет
  процесса-владельца. `result="refused"` — запись ПДн уничтоженного субъекта
  (`:subject_destroyed`), доменный исход; `outcome="destroyed"` — штатное чтение после уничтожения
  ключа: алерта на них нет.

Проверяется для меток хранилища ключей: `test/core/es/prom_ex_test.exs`, describe «группы метрик».

```yaml
# плохо — имя без префикса PromEx: такой серии нет, алерт не сработает никогда
- alert: OutboxQueueFailedGrowing
  expr: outbox_queue_count{status="failed"} > 0

# хорошо
- alert: OutboxQueueFailedGrowing
  expr: max(project_prom_ex_outbox_queue_count{status="failed"}) > 0
  for: 10m
```

### Отставание чтения Kafka

Gauge'и отставания `mq_kafka_reader_lag_*` (`Core.Mq.PromEx`, опция `kafka_readers:`) снимает
только владелец аренды топика (ADR-0033); нода без аренды отдаёт нули по партициям, которые
читала, — иначе `last_value` держал бы отставание, снятое при потере аренды. `lease` отдаёт
каждая нода с читателем: по нему `MqKafkaReaderNoLease` видит топик без владельца.

- Агрегировать SHOULD через `max` по `(component, topic, partition)`: отставание партиции есть
  только у одной ноды.
- Алерт на `lag_seconds` MUST нести условие `lag_messages > 0`: на пустом топике время с последнего
  сообщения растёт без отставания.
- `lag_seconds` известен с первого `commit` на ноде: сообщение, застрявшее первым после перехода
  аренды, `MqKafkaReaderLagging` не видит — его ловит `MqKafkaReaderBacklog`.
- `for:` у `MqKafkaReaderNoLease` MUST быть длиннее `lease_ttl_ms` читателя: аренду упавшей ноды
  никто не возьмёт до её истечения.
- `for:` у `MqKafkaReadErrors` и `MqKafkaCommitErrors` SHOULD быть длиннее окна `increase`:
  единичный отказ держит `increase > 0` одно окно, а длящийся повторяется — переподписка раз на
  backoff до `retry_max_ms`, аренда раз в треть `lease_ttl_ms`, commit на каждом повторе
  сообщения.
- `MqKafkaOffsetReset` и Kafka-вариант `MqDecodeDrops` MUST нести правую ветку, хотя читатель
  засевает серии при старте: сброс и пропуск приходят с первой пачкой после подписки — раньше
  первого скрейпа ноды.

```yaml
# плохо — пустой топик: время с последнего сообщения растёт, алерт горит без отставания
- alert: MqKafkaReaderLagging
  expr: max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_seconds) > 300

# хорошо
- alert: MqKafkaReaderLagging
  expr: >
    max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_seconds) > 300
    and on (component, topic, partition)
      max by (component, topic, partition) (project_prom_ex_mq_kafka_reader_lag_messages) > 0
  for: 5m
```

Тест `MqKafkaReaderLagging` на `promtool test rules` (правило «хорошо» в `alerts.yml`): партиция
`orders/0` отстаёт на ноде `a`, нода `b` без аренды отдаёт нули — алерт; `orders/1` пуста — тишина;
`users/0` разобрала отставание — тишина.

```yaml
rule_files: [alerts.yml]
tests:
  - interval: 1m
    input_series:
      - series: 'project_prom_ex_mq_kafka_reader_lag_seconds{instance="a", component="c", topic="orders", partition="0"}'
        values: '0+60x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_messages{instance="a", component="c", topic="orders", partition="0"}'
        values: '5x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_seconds{instance="b", component="c", topic="orders", partition="0"}'
        values: '0x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_messages{instance="b", component="c", topic="orders", partition="0"}'
        values: '0x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_seconds{instance="a", component="c", topic="orders", partition="1"}'
        values: '0+60x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_messages{instance="a", component="c", topic="orders", partition="1"}'
        values: '0x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_seconds{instance="a", component="c", topic="users", partition="0"}'
        values: '0+60x20'
      - series: 'project_prom_ex_mq_kafka_reader_lag_messages{instance="a", component="c", topic="users", partition="0"}'
        values: '5x7 0x13'
    alert_rule_test:
      - eval_time: 15m
        alertname: MqKafkaReaderLagging
        exp_alerts:
          - exp_labels: {component: c, topic: orders, partition: "0"}
```

### Возраст неподтверждённого сообщения Stream

Gauge `mq_reader_pending_age_seconds` (`Core.Mq.PromEx`, опция `stream_readers:`) — возраст
сообщения в работе: прочитанное подписчиком, но не подтверждённое `commit`. Возраст считает
reader в `snapshot/1` (сейчас минус timestamp чанка, из которого пришло сообщение); плагин
timestamp не разбирает. Пустой `pending` — 0.

- Timestamp чанка ставит брокер при записи, поэтому gauge меряет возраст сообщения, а не время
  обработки: отставший подписчик держит в `pending` старое сообщение, даже если обрабатывает его
  быстро. Различает их `for:`: у застрявшего `pending` не пустеет и возраст растёт ровно со
  временем, а опрос отставшего попадает и в окно между `commit` и следующим `get`, где gauge — 0, и
  `for:` начинается заново.
- Часы ноды брокера и ноды приложения расходятся: `<порог>` SHOULD быть на порядок больше их
  расхождения, отрицательный возраст плагин обрезает до 0.
- Агрегировать SHOULD через `max` по `(component, topic)`: так же сводит плагин повтор пары на
  ноде.
- Kafka-читатель этого gauge'а не отдаёт: застревание видно по `MqKafkaReaderLagging`.

Проверяется: `test/core/mq/prom_ex_test.exs`, describe «возраст pending stream reader».

### Запись DLQ в работе

Gauge `mq_dlq_reader_pending` (`Core.Mq.PromEx`, опция `dlq_readers:`) — есть ли у DLQ-читателя
запись в работе (0|1): `get` её захватил, `commit` ещё не пометил. Значение приходит из
`snapshot/1` читателя. Отдельного алерта нет: мёртвые и возвращённые в очередь записи видны по
`mq_dlq_count`. Агрегировать SHOULD через `max` по `(component, topic)`: так же сводит плагин
повтор пары на ноде.

Проверяется: `test/core/mq/prom_ex_test.exs`, describe «DLQ reader».

### Первое событие серии счётчика

Серия `counter` у `telemetry_metrics_prometheus_core` появляется после первого события сразу со
значением 1, и `increase(x[w]) > 0` этот инкремент не видит: прироста в окне нет. Условие алерта на
единичное событие по незасеянному счётчику MUST нести правую ветку — серию, которая есть сейчас и
у которой не было точек окно назад (ADR-0029). В таблице это все строки на `increase(...) > 0` без
`for:`.

```text
sum by (<метки>) (increase(x{<фильтр>}[w])) > 0
  or sum by (<метки>) (x{<фильтр>} unless last_over_time(x{<фильтр>}[w] offset w)) > 0
```

- `offset` и диапазон `last_over_time` MUST равняться окну `increase`: при меньшем `offset` серия,
  появившаяся раньше него, но внутри окна, выпадает из обеих веток; при меньшем диапазоне ложное
  срабатывание даёт уже разрыв скрейпа длиннее диапазона.
- `x offset w` вместо `last_over_time` — MUST NOT: единичный пропуск скрейпа оставляет staleness
  marker, и через окно правая ветка поднимает алерт по каждой ненулевой серии цели.
- Фильтр по меткам MUST повторяться в каждом `x`: без него правая ветка подняла бы алерт на новую
  серию чужого исхода (`result="ok"`).
- Значение правой ветки — полный счёт серии с запуска ноды, а не прирост за окно.
- Цена — ложное срабатывание, когда скрейп цели не проходил дольше окна: серия вернулась со старым
  значением, и правая ветка видит её новой. Проверка `up` в условии MUST NOT: после простоя ноды
  дольше окна она снова прячет первое событие.
- `EsProjectionRetrying` (`22-projections.md`) и `PromExCollectFailing` правой ветки не несут: у
  них `for:`, а отказ повторяется каждый цикл, пока длится, — второй инкремент рост видит.

```yaml
# плохо — серия появилась сразу с 1: прироста в окне нет, первое сообщение в DLQ молчит
- alert: MqSubscriberDlq
  expr: sum by (topic, dlq_topic) (increase(project_prom_ex_mq_subscriber_dlq_total[5m])) > 0

# хорошо
- alert: MqSubscriberDlq
  expr: >
    sum by (topic, dlq_topic) (increase(project_prom_ex_mq_subscriber_dlq_total[5m])) > 0
    or sum by (topic, dlq_topic) (project_prom_ex_mq_subscriber_dlq_total
      unless last_over_time(project_prom_ex_mq_subscriber_dlq_total[5m] offset 5m)) > 0
```

Новый счётчик под алерт на единичное событие с закрытым множеством меток SHOULD объявляться `sum`
по measurement `count` и засеваться `count: 0` по каждому значению меток при старте
процесса-владельца: серия существует до первого события, и условию в таблице хватает
`increase(x[w]) > 0`, если событие не приходит раньше первого скрейпа ноды (иначе — правая ветка,
«Отставание чтения Kafka»). Засевает владелец, а не плагин PromEx: метрики плагина подключаются к
telemetry после его сборки. `counter` прибавил бы 1 на событие засева; `sum` экспортируется в
Prometheus с типом `counter`, имя серии не меняется. Так засеяны
`es_projection_signal_{sent,received}_total` (`Core.Es.Projection.Listener`, ADR-0028).

```elixir
# плохо — `counter` прибавляет 1 на событие: засев `count: 0` дал бы серию с 1
counter(
  prefix ++ [:sync, :failed, :total],
  event_name: Telemetry.event([:sync, :failed]),
  tags: [:reason]
)

# хорошо — плагин считает `sum` по `count`
sum(
  prefix ++ [:sync, :failed, :total],
  event_name: Telemetry.event([:sync, :failed]),
  measurement: :count,
  tags: [:reason]
)

# хорошо — процесс-владелец засевает каждое значение закрытой метки при старте,
# отказ эмитит с `%{count: 1}`
@impl true
def handle_continue(:seed, state) do
  for reason <- ~w(timeout rejected)a,
      do: :telemetry.execute(Telemetry.event([:sync, :failed]), %{count: 0}, %{reason: reason})

  {:noreply, state}
end
```

Тест `MqSubscriberDlq` на `promtool test rules` (правило «хорошо» в `alerts.yml`): серия `orders`
появляется сразу с 1 — алерт; `users` стоит на 1 с начала — тишина; `bills` растёт — алерт;
`audit` пропустила один скрейп — тишина.

```yaml
rule_files: [alerts.yml]
tests:
  - interval: 1m
    input_series:
      - series: 'project_prom_ex_mq_subscriber_dlq_total{topic="orders", dlq_topic="orders.dlq"}'
        values: '_x5 1x20'
      - series: 'project_prom_ex_mq_subscriber_dlq_total{topic="users", dlq_topic="users.dlq"}'
        values: '1x25'
      - series: 'project_prom_ex_mq_subscriber_dlq_total{topic="bills", dlq_topic="bills.dlq"}'
        values: '1+1x25'
      - series: 'project_prom_ex_mq_subscriber_dlq_total{topic="audit", dlq_topic="audit.dlq"}'
        values: '1x2 stale 1x21'
    alert_rule_test:
      - eval_time: 8m
        alertname: MqSubscriberDlq
        exp_alerts:
          - exp_labels: {topic: orders, dlq_topic: orders.dlq}
          - exp_labels: {topic: bills, dlq_topic: bills.dlq}
```

## Дашборды PromEx

`Core.PromEx.Dashboards` выгружает оба набора — дашборды подсистем библиотеки и штатные дашборды
PromEx — одной задачей `mix core.dashboards.export`.

- Штатный набор — `standard/0`: `application`, `beam`, `phoenix`, `ecto`, `oban`.
  `defaults/1` включает дашборд по наличию его плагина в `plugins/0`; набор подсистем — по
  плагинам `Core.*.PromEx` и их опциям (ADR-0089, ADR-0116).
- Штатный дашборд рендерится из шаблона core `priv/dashboards/standard/<имя>.json.eex` тем же
  `PromEx.DashboardRenderer`, что и дашборд подсистемы: `otp_app`, `title`, `uid`, datasource,
  `dashboard_refresh` и префиксы метрик штатных плагинов — от модуля PromEx приложения. `uid` — от
  `otp_app` и имени, не от `title` и имени модуля PromEx.
- Шаблон штатного дашборда хранит панели в форме Grafana 11: `timeseries` вместо legacy `graph`,
  без мёртвых аннотаций и демо-значений переменных. Форму задаёт шаблон; миграции legacy-панелей и
  исправлений по заголовкам в пути штатных дашбордов нет.
- Обновление `:prom_ex` MUST NOT менять штатные дашборды молча. SHA-256 upstream-шаблонов штатного
  набора (`application`, `beam`, `phoenix`, `ecto`, `oban`) зафиксированы в тестовых данных по
  имени файла (`test/support/prom_ex_template_sentinel.ex`, ADR-0116); расхождение роняет тест с
  перечнем изменившихся шаблонов и командой сравнения версий. Порядок разбора: diff upstream,
  перенос изменений в шаблоны core, затем отдельный осознанный коммит сумм
  (`Core.PromExTemplateSentinel.snippet/0` печатает литерал). Обновление сумм по
  `UPDATE_*`-переменной MUST NOT.

```elixir
# плохо — обновить суммы под текущий :prom_ex без разбора upstream
# хорошо — diff upstream, перенос изменений в шаблон core, затем отдельный коммит сумм
Core.PromExTemplateSentinel.snippet()
```

  Проверяется: `test/core/prom_ex/prom_ex_template_sentinel_test.exs` — подмена суммы или файла
  шаблона роняет тест с перечнем изменившихся шаблонов и командой сравнения версий.
- Форма панелей штатного дашборда — та же норма, что у дашбордов подсистем и доменных
  (`deps/core/docs/rules/app/21-observability.md`, «Форма панелей»): `assert_form!/3` их не
  исключает по имени файла. Сводка несёт легенду и не несёт растущую метку; график с растущей
  меткой — таблица справа и фильтр переменной дашборда (`multi`, All, `allValue: ".*"`).
  Переменные шаблона выбирают метки, по которым он строит серии: `method`, `path`, `transport`,
  `command`, `source`, `state`, `worker`, `queue`, `circuit_breaker`.
- `assert_form!/3` сверяет PromQL панелей и `label_values` переменных с метриками, которые
  объявляет плагин дашборда и `PromEx.Plugins.PromEx`. Понимаются селектор `metric{...}`,
  `__name__=~"…"` (каждая альтернатива — якорно, как в PromQL) и `label_values(...)`; голая
  метрика без `{...}` (в том числе чужой или опечатанный префикс) — нарушение `:query_form`,
  необъявленная метрика — `:undeclared_metric`, молчаливого пропуска нет. Опции плагина берутся
  из `plugins/0` с умолчанием `otp_app:` — как в `PromEx.init_plugins/3`; дашборд плагина,
  которого в `plugins/0` нет, пропускается. Объявления строятся вызовами `event_metrics/1`,
  `polling_metrics/1`, `manual_metrics/1`: `Ecto`, `Phoenix` и `Oban` заодно ставят
  telemetry-прокси, повторный вызов получает `{:error, :already_exists}`, и обработчики не
  дублируются. Проверяется: `test/core/prom_ex/dashboards_test.exs`,
  `test/core/prom_ex/dashboards_standard_test.exs`.
- Серия-скорость MUST нести единицу скорости Grafana: байты в секунду — `Bps`, счётчики в
  секунду — `ops`; ответ на интервал (`increase(...)`), сводка-счётчик и таблица оставляют
  `locale`. Панель, которую upstream PromEx рисовал с `nullPointMode: "null as zero"`, MUST нести
  `custom.spanNulls: true`: `timeseries` Grafana 11 не заполняет разрыв нулём — `noValue`
  действует на пустое поле целиком, а пропуски Prometheus не заполняет и трансформация;
  `spanNulls` соединяет линию через разрыв, нули в разрыве остаются зоной стенда.
  Проверяется: `test/core/prom_ex/dashboards_standard_test.exs`.
- Golden-выгрузок штатных дашбордов нет: исходник — шаблон, а тест проверяет рендер с тестовыми
  подстановками — валидный JSON, стабильный `uid`, состав и заголовки панелей, прохождение
  `assert_form!/3`. Расхождение выгрузки потребителя с рендером по-прежнему ловит
  `assert_fresh!/2`.
- Дымовой тест дашбордов — тег `:grafana` и цель `make test-grafana`; стенд —
  `deploy/infra/monitoring.yml` (`make monitoring-up` / `make monitoring-down`): Prometheus
  скрейпит себя, datasource Grafana создаёт тест через HTTP API. Тест рендерит штатный набор
  настоящего модуля PromEx-фикстуры, загружает каждый дашборд в Grafana и отправляет каждый
  запрос панели в Prometheus `/api/v1/query`. Требуется HTTP 200 и `status: "success"` —
  разобранный PromQL; непустая серия не требуется и на стенде не появляется. Наличие данных
  проверяется на живом приложении, не в библиотеке. Переменные шаблона подставляются перед
  запросом (`$interval` — `1m`, остальные — `.*`), неудача называет дашборд, панель и запрос.
  Скриншоты и визуальное сравнение MUST NOT. Обычный `mix test` стенд не требует: тег исключён.
- Панели штатных дашбордов, выбирающие поле по метке, несут `labelsToFields` в шаблоне:
  `Application Name`, `Application Version`, `Application Modules Loaded`, `Application Git SHA`,
  `Application Git Author`, `Server URL`. `OTP Major Version` остаётся без него: метрика не несёт
  метку `version`, версия — значение.
- `dashboard_refresh` в `dashboard_assigns/0` — интервал обновления, умолчание `"15s"`.
- `stale/2` / `assert_fresh!/2` покрывают оба набора; `surplus/2` / `assert_no_surplus!/2` —
  выгрузки вне `defaults/1` (файл остался после смены `plugins/0`). Нормы потребителя —
  `deps/core/docs/rules/app/21-observability.md`.
- `migrate_graph_panels/1` публичная: приложение MAY применить её к своему legacy-дашборду —
  единица и подпись оси, `min`/`max`, лог-шкала, вторая ось из `seriesOverrides`, форма линии и
  легенды переносятся в `timeseries`; на мигрированном дашборде повторный вызов ничего не меняет.
  Штатные дашборды core через неё не рендерятся: их форма — в шаблоне.

## Связанные правила

- Цепочка outbox и её спаны — `14-events-outbox.md`
- Границы библиотеки и конфигурация — `10-architecture.md`
- Уровни и формат логов — `20-agreements.md`
- Тесты — `19-testing.md`
- Алерты проекций — `22-projections.md`
- Персональные данные — `23-personal-data.md`
- Разбор записей `:failed` по алертам очереди — `deps/core/docs/rules/app/14-events-outbox.md`
