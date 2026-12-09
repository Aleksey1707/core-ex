# Core

Shared-фундамент Elixir-приложений: доменные примитивы, кодеки, репозитории поверх
PostgreSQL, event store, transactional outbox, адаптеры брокеров и PromEx-плагины.

Библиотека **host-agnostic**: она не знает ни имени приложения-потребителя, ни его
домена, ни его роутера с эндпоинтом. Всё, что ей нужно, приходит через конфигурацию
(`Core.Config`), опции макросов и `opts` OTP-процессов.

## Состав

| Namespace | Назначение |
|---|---|
| `Core.Prim.*`, `Core.Enum`, `Core.Validator.*` | доменные примитивы с валидацией и типами |
| `Core.Codec`, `Core.Codec.Facade`, `Core.Codec.Plugin`, `Core.Codec.Redump` | wire-профили и entity-фасады (dump/load) |
| `Core.Context`, `Core.Error`, `Core.Exc`, `Core.Result`, `Core.Option` | сквозные контракты вызова и ошибок |
| `Core.DAO` | билдер `Ecto.Repo` потребителя (обёртка транзакций под after-commit хуки) |
| `Core.Repo`, `Core.Repo.Pg*`, `Core.Repo.Sc` | контракт репозитория, реализация на Ecto/Postgres, shadow copy |
| `Core.Es.*` | доменные события и их wire-конверт, event-sourced агрегат и его write-репозиторий, event store, маппинг в outbox |
| `Core.Transact` | аннотация `@transact`: транзакция команды с повтором после отказа хранилища (`Core.Es.Transact.run/2`) |
| `Core.Outbox.*` | transactional outbox: запись, поллер, доставка, чистильщик |
| `Core.Mq.*`, `Core.PubSub.*` | адаптеры RabbitMQ Stream / Kafka и контракты pub/sub (клиенты — опциональные зависимости, см. ниже) |
| `Core.Web.*` | граница HTTP: обёртка ответа, разбор параметров и заголовка `Prefer`, `%Error{}` → HTTP-статус, сведения событий на wire, сервер метрик |
| `Core.Otel`, `Core.Otel.Messaging`, `Core.Otel.Span`, `Core.Otel.LogFilter` | пропагация OpenTelemetry через outbox и брокер, аннотация `@span`, `trace_id` в metadata логов |
| `Core.Helper.*` | транзакции, savepoint, advisory-локи, after-commit хуки |
| `Core.*.PromEx` | плагины метрик для outbox, MQ, event sourcing, кешей, воркеров, cgroup |

Usecase MAY нести аннотацию `@transact`: тело функции исполняется в транзакции команды
`Core.Es.Transact.run/2` с повтором после отказа хранилища. Опции — `retries:` и `dao:`,
значение проверяется на сборке; ручной вызов остаётся равноправным:

```elixir
defmodule Project.Checkout.Submit do
  use Core.Transact

  @transact []
  def run(id, version, command, %Core.Context{} = context) do
    with {:ok, {events, _order}} <-
           @repo.get_decision(id, version, context, &Order.execute(&1, command)),
         do: @repo.append(events, context)
  end
end
```

## Подключение

```elixir
# mix.exs потребителя
{:core, git: "https://github.com/Aleksey1707/core-ex", tag: "v0.19.0-rc.4"}
```

## Опциональные зависимости: адаптеры брокеров

Клиентские библиотеки брокеров объявлены `optional: true` и **не приходят потребителю
транзитивно**. Приложению, которому нужен только RabbitMQ Stream, не придётся собирать
`brod` с его нативной зависимостью (`crc32cer` — NIF, требует C-toolchain в образе сборки),
и наоборот. Кодеки сжатия Kafka (`snappyer`, `lz4b`, `ezstd` — тоже NIF) `brod` не тянет:
потребитель объявляет нужный сам, если продюсер или топик их использует.

| Нужен адаптер | Объявите у себя | Появятся модули |
|---|---|---|
| RabbitMQ Stream | `{:rabbitmq_stream, "~> 0.4.2"}` | `Core.Mq.Stream.Connection`, `Core.Mq.Stream.Reader` |
| Kafka | `{:brod, "~> 4.7"}` | `Core.Mq.Kafka.Writer`, `Core.Mq.Kafka.Reader` |
| ни одного | — | остальное работает как обычно |

Handle `Core.Mq.Kafka.Writer` — id клиента `:brod` (атом). Клиента стартует дерево приложения,
продюсеры — по первому запросу (`auto_start_producers: true`); подключение, SASL и TLS —
опции клиента:

```elixir
children = [
  %{
    id: Project.Kafka,
    start: {:brod, :start_link_client, [[{"kafka", 9092}], Project.Kafka, [auto_start_producers: true]]}
  }
]

Core.Mq.Kafka.Writer.put_many(Project.Kafka, messages)
```

`Core.Mq.Kafka.Reader` — `Mq.ReaderReliable` поверх того же клиента без consumer group: смещения
и аренда топика (его читает одна нода) — в таблицах БД приложения, миграция — «Что предоставляет
потребитель», пункт «Миграции». Работает на любой Kafka ≥ 0.11, в том числе без KIP-848.
Консьюмер партиции у `:brod` принимает одного подписчика: читателям одного топика с разными
`subscriber_name` нужны разные клиенты. Решение и цена —
`docs/adr/0033-kafka-reader-without-consumer-group.md`.

```elixir
{Core.Mq.Kafka.Reader,
 client: Project.Kafka,
 topic: Core.Mq.Topic.new!("orders"),
 subscriber_name: Core.Mq.SubscriberName.new!("project.orders"),
 repo: Project.Infra.DAO,
 name: Project.Orders.Reader}
```

Всё, что не зависит от конкретного клиента, компилируется всегда: `Core.Mq.Writer` /
`Core.Mq.ReaderReliable` (behaviour), `Core.Mq.Stream.Writer` (получает connection-модуль
в `opts`), `Core.Mq.Stream.Credentials`, `Core.Mq.Stream.Codec`, `Core.Mq.Kafka.Partitioner`,
`Core.Mq.Kafka.Migration`, `Core.Mq.Kafka.Reader.Store`, `Core.Mq.Dlq.*`, `Core.Outbox.Delivery.Mq`,
`Core.PubSub.*`, `Core.Mq.PromEx`. Свой адаптер под другой брокер подключается реализацией
behaviour — менять библиотеку для этого не нужно.

Контракты задают порядок и обработку ошибок, но **не** представление на проводе: оно —
свойство адаптера (`Core.Mq.Stream.Codec` заворачивает сообщение в JSON с base64-телом,
`Core.Mq.Kafka.Writer` пишет нативно). Потребители одного топика обязаны читать тем же
адаптером, каким он написан; подробности — `docs/rules/10-architecture.md`.

Модули адаптеров объявлены под `if Code.ensure_loaded?/1`: без клиента их просто нет,
и обращение к ним даёт `UndefinedFunctionError`, а не ошибку компиляции библиотеки.

> **Клиент, добавленный после первой сборки.** Обычно достаточно `mix deps.get && mix compile`:
> Mix пересобирает зависимость, когда в том же прогоне собирает её optional-зависимость.
> Пересборки **не** будет, если клиент уже лежал собранным в `_build` (удалили и вернули,
> переключение веток) или `core` подключён как `path:`-зависимость (локальная разработка) —
> тогда адаптер останется отсутствующим, хотя клиент уже в `deps`:
> ```bash
> mix deps.compile core --force
> ```
> Удаление клиента адаптер из `_build` не убирает — он остаётся, пока `core` не пересоберётся.
> Оба расхождения ловит `ensure_available!/0` (см. «Проверка конфигурации на старте»).

## Опциональные зависимости: OpenAPI-схемы

`open_api_spex` тоже объявлен `optional: true`: описывать API через OpenAPI — выбор приложения.

| Нужно | Объявите у себя | Появится |
|---|---|---|
| схема события страницы событий | `{:open_api_spex, "~> 3.21"}` | модуль с `use Core.Web.Event` — ещё и схема события (`schema/0`), при `labels: true` — и вложенная схема сведений `Detail` со схемами видов; опция `user_ref: [schema:]` становится обязательной |
| схема обёртки ответа | `{:open_api_spex, "~> 3.21"}` | `Core.Web.Response.Schema`: `success(data)` / `success()` / `page(item)` — схемы успеха и страницы со схемой данных аргументом, `error()` — схема `ErrorResponse` на все статусы ошибки |
| без OpenAPI | — | `use Core.Web.Event` порождает только дамп `to_wire/2` |

Для `use Core.Web.Event` наличие `open_api_spex` проверяется при раскрытии `use` в модуле
приложения, а не при сборке `core`: пересобирать `core` после добавления зависимости не нужно —
достаточно пересобрать модуль с `use` (`mix compile --force`). `Core.Web.Response.Schema` —
модуль самой библиотеки и собирается вместе с `core`, как адаптер брокера: добавленный позже
`open_api_spex` требует пересборки `core` (`mix deps.compile core --force`), иначе сборка спеки
падает `UndefinedFunctionError`. Решение — `docs/adr/0064-openapi-schemas-optional.md`,
`docs/adr/0065-response-wrapper-schema-functions.md`.

## Опциональные зависимости: служба учёта ошибок

`sentry` объявлен `optional: true`: службу учёта ошибок подключает приложение, которому она нужна.

| Нужно | Объявите у себя | Появится |
|---|---|---|
| отчёт о критической ошибке | `{:sentry, "~> 14.0"}` | `Core.Web.CriticalError.report/2`: запись в службу и идентификатор ошибки для обёртки 500 |

`Core.Web.CriticalError` собирается вместе с `core`: добавленный позже `sentry` требует пересборки
`core` (`mix deps.compile core --force`). Конфигурация SDK — у приложения
(`docs/rules/21-observability.md`, «Отчёт о критической ошибке»). Решение —
`docs/adr/0071-error-id-in-500-wrapper.md`.

## Конфигурация

Всё, что читает библиотека, лежит под её собственным приложением `:core`.

### Обязательные ключи

```elixir
config :core,
  otp_app: :project,
  dao: Project.Infra.DAO,
  codec: Project.Codec.Internal
```

| Ключ | Тип | Назначение |
|---|---|---|
| `otp_app` | `atom()` | приложение, в app-env которого потребитель держит свои DI-ключи «behaviour → реализация». Читается `Core.Config.repo!/1` на компиляции call site, поэтому задаётся в `config.exs`, а не в `runtime.exs`. Второе чтение не под `:core` — `Core.Config.ecto_repos/0`: `:ecto_repos` приложения на каждой пробе readiness, чтобы `Core.Web.HealthPlug` видел тот же список репозиториев |
| `dao` | `module()` | `Ecto.Repo` приложения |
| `codec` | `module()` | entity-фасад Codec для внутреннего wire (БД / outbox) |

### Опциональные ключи

| Ключ | Тип | Дефолт | Назначение |
|---|---|---|---|
| `tz` | `String.t()` | `"Etc/UTC"` | часовой пояс приложения (`datetime_tz: :app` в кодеках, `Prim.Date*`) |
| `telemetry_prefix` | `[atom()]` | `[otp_app()]` | префикс имён telemetry-событий Core |
| `clock` | `module()` | `Core.Clock.System` | доменное время `Core.Clock`; в тестах — `Core.Clock.Test` |

### Подсистемы

```elixir
# Ключ шифрования секретов (Fernet, 32 байта в base64) — только приложению, использующему
# `Core.Security.Secret`. Проверяется на старте — `Core.Security.Secret.ensure_configured!/0`.
config :core, Core.Security.Secret, secret_key: System.fetch_env!("SECRET_ENCRYPTION_KEY")

# Встроенное хранилище ключей субъектов — только приложению с ПДн в событиях. KEK — набор версий
# (положительные целые, ключи по 32 байта в base64) с явной текущей; секрет индекса — 32 байта,
# отдельно от KEK и без версии. Проверяется на старте —
# `Core.Es.Personal.KeyStore.Pg.ensure_configured!/0`.
config :core, Core.Es.Personal.KeyStore.Pg,
  keks: %{1 => System.fetch_env!("PD_KEK_1")},
  current_kek: 1,
  index_secret: System.fetch_env!("PD_INDEX_SECRET")
```

Сборке ни KEK, ни секрет индекса не нужны: конфигурация читается при обращении к хранилищу.
Свою реализацию порта (`Core.Es.Personal.KeyStore`: Vault, KMS, СКЗИ) подключает
`config :core, Core.Es.Personal.KeyStore, Project.KeyStore` — тогда ключ
`Core.Es.Personal.KeyStore.Pg` не нужен. Нормы — `docs/rules/23-personal-data.md`, «Хранилище
ключей».

KEK ротирует `mix es.personal.rewrap`: перевёртка ключей субъектов на `current_kek` пачками со
статусом по версиям до и после. Порядок шагов — `deps/core/docs/rules/app/23-personal-data.md`,
«Ротация KEK».

Настройки outbox (поллеры, интервалы, размер батча, TTL) библиотека из конфигурации не читает:
они приходят опциями в дерево очереди `Core.Outbox.Supervisor` («Supervision» ниже). Где их
держать и из каких env читать — конвенция приложения,
`deps/core/docs/rules/app/14-events-outbox.md`, «Конфигурация».

### Реализации репозиториев

Ключа не требуют: реализация выводится из имени behaviour по конвенции `<Behaviour>.Pg`
(`Core.Config.repo!/1`, `Core.Config.outbox_repo/0`, `Core.Config.key_store/0`).
`config :core, Core.Outbox.Repo`, `config :core, Core.Es.Personal.KeyStore` и
`config :project, <Behaviour>` нужны только при подмене реализации — например тестовой
или in-memory. Решение и его цена — `docs/adr/0006-repo-impl-resolved-by-convention.md`.

### Проверка конфигурации на старте

```elixir
def start(_type, _args) do
  Core.Config.validate!()
  # только приложению, использующему `Core.Security.Secret`:
  Core.Security.Secret.ensure_configured!()
  # только приложению с ПДн в событиях на встроенном хранилище ключей:
  Core.Es.Personal.KeyStore.Pg.ensure_configured!()
  # опционально — только если приложение действительно поднимает адаптер:
  Core.Mq.Stream.ensure_available!()
  Core.Mq.Kafka.ensure_available!()
  ...
end
```

Проверки старта компонента стоят в его корне, а не в `start/2`
(`docs/rules/app/17-otp-concurrency.md`, «Компонент»). Проверки очереди — единственность на
кластере и непересечение фильтров поллеров — делает её дерево `Core.Outbox.Supervisor` при старте.

`validate!/0` проверяет, что обязательные ключи заданы, `dao` и `codec` загружаются
и экспортируют нужные функции, реализации `Core.Outbox.Repo` и `Core.Es.Personal.KeyStore`
экспортируют колбэки, а `tz` известен базе часовых поясов.

`Core.Es.Personal.KeyStore.Pg.ensure_configured!/0` проверяет только форму конфигурации
хранилища ключей — `current_kek` в наборе, длины, уникальность версий, наличие секрета индекса — и
к базе не обращается. Без конфигурации первая операция хранилища поднимает `ArgumentError`.

`Core.Mq.Stream.ensure_available!/0` / `Core.Mq.Kafka.ensure_available!/0` — опциональные
проверки для тех, кто использует соответствующий адаптер. Различают два случая и дают
понятную ошибку при старте приложения, а не `UndefinedFunctionError` на первом вызове
адаптера в глубине supervisor-дерева: клиента нет в `deps`; клиент есть, но `core` собран
без него и не пересобран (`mix deps.compile core --force`). Звать только если адаптер
действительно используется.

## Что предоставляет потребитель

1. **`Ecto.Repo`** — через `Core.DAO`: это `use Ecto.Repo` плюс обёртка `transact/1,2`
   и `transaction/1,2` в `Core.Helper.AfterCommit.wrap/1`, без которой after-commit хуки
   (wake поллера outbox и читателей проекций, эталон `Repo.Sc` в `Repo.Pg.StateStored`) молча не
   выполняются:

   ```elixir
   defmodule Project.Infra.DAO do
     use Core.DAO,
       otp_app: :project,
       adapter: Ecto.Adapters.Postgres
   end
   ```

   Опции идут в `use Ecto.Repo` как есть; `otp_app:` и `adapter:` обязательны
   (`CompileError` при отсутствии).

2. **Codec-профили и фасады** — `use Core.Codec` для Prim-профилей, `use Core.Codec.Facade`
   для entity-фасадов. В список плагинов фасада **обязан** входить `Core.Outbox.Codec`,
   иначе `Core.Outbox.Repo.Pg.Schema` не сможет писать и читать записи очереди.
   Рабочий пример — `test/support/codec_fixture.ex`.

3. **Миграции.** DDL таблицы `outbox` живёт в `Core.Outbox.Migration`; потребитель заводит
   миграцию со своим timestamp и делегирует туда:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateOutbox do
     use Ecto.Migration

     defdelegate up, to: Core.Outbox.Migration
     defdelegate down, to: Core.Outbox.Migration
   end
   ```

   `mix ecto.migrate` работает без дополнительных путей, а изменение схемы приезжает с
   обновлением зависимости: миграция самой библиотеки (`priv/repo/migrations`) делегирует
   туда же, поэтому у потребителя накатывается ровно та схема, против которой гоняются её
   тесты. Колонки и состав индексов — контракт, имена индексов — нет.

   Хранилище событий `es_events`, снапшоты агрегатов `es_snapshots` и чекпоинты проекций
   `es_checkpoints` — так же, DDL всех трёх таблиц живёт в `Core.Es.Migration`:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateEsEvents do
     use Ecto.Migration

     defdelegate up, to: Core.Es.Migration
     defdelegate down, to: Core.Es.Migration
   end
   ```

   Строку `es_checkpoints` проекции, убранной из кода, удаляет миграция потребителя вместе с её
   таблицами — `Core.Es.Migration.delete_checkpoint/1`; библиотека строк сама не удаляет.

   Резервы изменяемых уникальных ключей event-sourced агрегатов `es_key_reservations`
   (`key_reservations:` у `use Core.Es.Aggregate.Repo.Pg`) — отдельной миграцией, DDL живёт в
   `Core.Es.KeyReservation.Migration`:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateEsKeyReservations do
     use Ecto.Migration

     defdelegate up, to: Core.Es.KeyReservation.Migration
     defdelegate down, to: Core.Es.KeyReservation.Migration
   end
   ```

   Ключи субъектов встроенного хранилища ключей `es_subject_keys` — приложению с ПДн в событиях,
   отдельной миграцией в той же базе, что `es_events`; DDL живёт в
   `Core.Es.Personal.KeyStore.Migration`:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateEsSubjectKeys do
     use Ecto.Migration

     defdelegate up, to: Core.Es.Personal.KeyStore.Migration
     defdelegate down, to: Core.Es.Personal.KeyStore.Migration
   end
   ```

   Вместе с ней приезжает `mix outbox.requeue --all` / `--id <uuid>` — возврат записей из
   `:failed` в очередь (runbook в `deps/core/docs/rules/app/14-events-outbox.md`). Задача поднимает
   приложение потребителя и берёт репозиторий из `Core.Config.outbox_repo/0`. В релизе —
   `Core.Outbox.Release.requeue/1`.

   Смещения и аренда `Core.Mq.Kafka.Reader` — таблицы `mq_kafka_offsets` и `mq_kafka_leases`,
   DDL живёт в `Core.Mq.Kafka.Migration` и собирается без клиента `:brod`:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateMqKafkaReader do
     use Ecto.Migration

     defdelegate up, to: Core.Mq.Kafka.Migration
     defdelegate down, to: Core.Mq.Kafka.Migration
   end
   ```

   Строки `mq_kafka_offsets` вручную не удаляются: без строки партиция читается со стартовой
   позиции читателя — по умолчанию с начала топика.

   DLQ подписчиков в Postgres (`Core.Mq.Dlq`) — таблица `mq_dlq`, DDL живёт в
   `Core.Mq.Dlq.Migration`:

   ```elixir
   defmodule Project.Infra.DAO.Migrations.CreateMqDlq do
     use Ecto.Migration

     defdelegate up, to: Core.Mq.Dlq.Migration
     defdelegate down, to: Core.Mq.Dlq.Migration
   end
   ```

   Вместе с ней приезжает `mix mq.dlq.requeue --all` / `--topic <топик>` / `--id <id>` — возврат
   записей в обработку; в релизе — `Core.Mq.Dlq.Release.requeue/2` (runbook в
   `deps/core/docs/rules/app/14-events-outbox.md`, «DLQ в Postgres»).

4. **DI репозиториев** — по конвенции, а не по конфигурации. Call site резолвит реализацию
   через `Core.Config.repo!/1`:

   ```elixir
   alias Core.Config

   require Config

   @repo Config.repo!(Project.Domain.<BC>.<Aggregate>.Repo)
   ```

   Без ключа берётся `Project.Domain.<BC>.<Aggregate>.Repo.Pg`. Ключ под своим `otp_app`
   нужен только при подмене:

   ```elixir
   config :project, Project.Domain.<BC>.<Aggregate>.Repo,
     Project.Domain.<BC>.<Aggregate>.Repo.Memory
   ```

   Прямой `Application.compile_env!/2` на доменный behaviour — нарушение
   (`docs/rules/13-repos.md`, «DI»). Проверяется линтером библиотеки, шагом вашего `make`:

   ```bash
   elixir deps/core/scripts/boundary_lint.exs --consumer lib test
   ```

5. **Supervision.** Библиотека не имеет своего OTP-приложения: готовые деревья
   (`Core.Outbox.Supervisor`, `Core.Es.Projection.Supervisor`,
   `Core.PubSub.MqSubscriberReliable.Supervisor`) и `Core.Mq.Stream.Connection` поднимает
   `Application` потребителя. Пример старта — `test/test_helper.exs`.

   Очередь outbox поднимает только её дерево: оно стартует соединение, writer'ы, поллеры и
   cleaner, проверяет единственность на кластере и разбиение топиков и само будит поллеры после
   вставки. Опции и их смысл — moduledoc `Core.Outbox.Supervisor`; `max_attempts` считает
   record-отказы записи до `:failed` — отказы брокера попыток не расходуют:

   ```elixir
   {Core.Outbox.Supervisor,
    enabled: true,
    cluster_query: System.get_env("DNS_CLUSTER_QUERY"),
    context_factory: &Project.ContextFactory.system/0,
    pollers: [
      [
        name: ProjectApp.Outbox.Poller,
        label: "stream",
        writer:
          {Core.Mq.Stream.Writer,
           connection: Project.Mq.Connection, reference_prefix: "project-outbox", name: ProjectApp.Outbox.Writer}
      ]
    ],
    poll_interval_ms: 1_000,
    idle_min_ms: 50,
    batch_size: 100,
    lock_duration_seconds: 60,
    max_attempts: 10,
    published_ttl_seconds: 604_800,
    cleaner_interval_ms: 3_600_000}
   ```

   Проекция — одна на read-модель: `<ReadModel>.Projection` лежит в каталоге read-модели рядом
   с её View и ReadRepo, `name:` называет read-модель (`deps/core/docs/rules/app/13-repos.md`,
   «Read-модель»). Проекции гоняет одно дерево `Core.Es.Projection.Supervisor` со всем списком
   проекций приложения на каждой ноде; опции и дефолты — в его moduledoc. Config и env
   библиотека не читает: рекомендуемые env — `ES_PROJECTIONS_*` в `config/runtime.exs`,
   длительности — через `Core.DurationParser`. Список и опции удобно собрать одной функцией корня
   из объявлений контекстов — её же принимает `watch_list/1`
   (`docs/rules/app/17-otp-concurrency.md`, «Объявления контекста»):

   ```elixir
   # config/runtime.exs
   duration = &Core.DurationParser.to_timeout!(System.get_env(&1, &2))

   config :project, Core.Es.Projection.Supervisor,
     enabled: System.get_env("ES_PROJECTIONS_ENABLED", "true") == "true",
     batch_size: String.to_integer(System.get_env("ES_PROJECTIONS_BATCH_SIZE", "100")),
     idle_min_ms: duration.("ES_PROJECTIONS_IDLE_MIN", "50ms"),
     poll_interval_ms: duration.("ES_PROJECTIONS_POLL_INTERVAL", "1s"),
     retry_min_ms: duration.("ES_PROJECTIONS_RETRY_MIN", "1s"),
     retry_max_ms: duration.("ES_PROJECTIONS_RETRY_MAX", "30s"),
     shutdown: duration.("ES_PROJECTIONS_SHUTDOWN", "30s"),
     await_min_ms: duration.("ES_PROJECTIONS_AWAIT_MIN", "10ms"),
     await_max_ms: duration.("ES_PROJECTIONS_AWAIT_MAX", "100ms"),
     notifications: System.get_env("ES_PROJECTIONS_NOTIFICATIONS", "true") == "true"

   # lib/project_app/application.ex — проекции объявляет контекст: <BC>.Supervision.projections/0
   def projection_opts do
     [projections: Enum.flat_map(ProjectApp.contexts(), & &1.projections())] ++
       Application.fetch_env!(:project, Core.Es.Projection.Supervisor)
   end

   children = [Project.Infra.DAO, {Core.Es.Projection.Supervisor, projection_opts()}]
   ```

   `enabled: false` — дерево не стартует (`:ignore`); так ставится в `config/test.exs` вместе с
   `await: :inline`: тест прогоняет проекцию сам — `Core.Es.Projection.Test.run_until_idle/2`, а
   `Projection.await/3` в usecase прогоняет её в процессе теста.

   `notifications:` — сигнал чекпоинта между нодами: пачка шлёт `NOTIFY`, слушатель ноды держит
   по соединению на каждый различный `repo:` проекций — учтите их в лимитах базы и пулера. Одна
   нода — `false`: сигнала внутри ноды хватает. За pgbouncer в transaction mode `LISTEN` через
   пулер уведомлений не получает — keyword с прямым хостом, опции соединения поверх
   `repo.config()`: `notifications: [hostname: System.fetch_env!("DB_DIRECT_HOST")]`.

   Процесс event-sourced агрегата (`use Core.Es.Aggregate.Process`) — элемент `{Agg.Process, opts}`
   с `enabled:` на агрегат; опции и дефолты — в moduledoc `Core.Es.Aggregate.Process`. `enabled:`
   обязательна. `true` — дерево из `Registry` и `DynamicSupervisor`: команды агрегата идут в его
   процесс на id, который стартует в первой команде и уходит по простою; в `watch_list` плагина
   `Core.Workers.PromEx` — `Agg.Process.watch_list/1` с теми же опциями. `false` — элемент не
   стартует (`:ignore`), а `Agg.Process.execute` исполняет команду в вызывающем процессе — так
   ставится в тестах.

   ```elixir
   # lib/project_app/application.ex — процессы объявляет контекст: <BC>.Supervision.processes/0
   def processes, do: Enum.flat_map(ProjectApp.contexts(), & &1.processes())
   def process_opts(process), do: Application.fetch_env!(:project, process)

   children = [Project.Infra.DAO | Enum.map(processes(), &{&1, process_opts(&1)})]
   ```

6. **Регистрация PromEx-плагинов** в модуле `use PromEx`:

   ```elixir
   def plugins do
     [
       {Core.Outbox.PromEx, poll_rate: 5_000},
       {Core.Mq.PromEx,
        poll_rate: 5_000,
        stream_readers: {ProjectApp.PromEx.Mq, :stream_readers, []},
        kafka_readers: {ProjectApp.PromEx.Mq, :kafka_readers, []},
        dlq_readers: {ProjectApp.PromEx.Mq, :dlq_readers, []},
        dlq_repo: Project.Infra.DAO},
       {Core.Workers.PromEx, poll_rate: 5_000, watch: {ProjectApp.Application, :watch_list, []}},
       {Core.Cache.PromEx, poll_rate: 5_000, sizes: {ProjectApp.PromEx.Caches, :sizes, []}},
       {Core.Cgroup.PromEx, poll_rate: 5_000},
       {Core.Es.PromEx,
        poll_rate: 5_000,
        projections: {ProjectApp.Application, :projection_opts, []},
        processes: {ProjectApp.Application, :processes, []}}
     ]
   end
   ```

   Читатели проекций в `watch:` — `Core.Es.Projection.Supervisor.watch_list(projection_opts())`
   в `ProjectApp.Application.watch_list/0`: при `enabled: false` элементов нет, и нода без дерева не
   показывает `up=0`.

   `Core.Es.PromEx` без `projections:` и `processes:` строит только event-метрики. `projections:` —
   тот же провайдер опций дерева, что у `{Core.Es.Projection.Supervisor, projection_opts()}`:
   из него плагин берёт список проекций ноды для отставания, пересборки, `outdated` и сирот
   чекпоинтов. `processes:` — список модулей процесса агрегата, тот же
   `ProjectApp.Application.processes/0`, что у дерева.

7. **Дашборды подсистем библиотеки и штатные PromEx** выгружаются задачей в каталог provisioning Grafana:

   ```bash
   mix core.dashboards.export --module ProjectApp.PromEx
   ```

   Набор по умолчанию — по `plugins/0`:

   | Дашборд | Входит в набор |
   |---|---|
   | `outbox` | при `Core.Outbox.PromEx` |
   | `mq` | при `stream_readers:` у `Core.Mq.PromEx` (старый ключ `readers:` не в счёт) |
   | `kafka` | при `kafka_readers:` у `Core.Mq.PromEx`; DLQ-панели пусты без `dlq_repo:` — репозитория с таблицей `Core.Mq.Dlq.Migration` |
   | `es` | при `Core.Es.PromEx` |
   | `cache` | при `Core.Cache.PromEx` |
   | `workers` | при `Core.Workers.PromEx` |
   | `container` | при `Core.Cgroup.PromEx` — память контейнера |
   | `external` | при `Core.External.PromEx` |
   | `application`, `beam`, `phoenix`, `ecto`, `oban` | штатные PromEx — при наличии плагина в `plugins/0` |

   Штатные дашборды PromEx выгружает та же задача: core рендерит шаблоны `:prom_ex` и приводит
   панели `graph` к `timeseries` Grafana 11, поэтому `mix prom_ex.dashboard.export` для них больше
   не используется. `uid` у подсистемных и штатных дашбордов считается одинаково — от `otp_app` и
   имени файла, а не от `title` и имени модуля PromEx. Выгрузка штатного дашборда, сделанная PromEx
   до перехода на `mix core.dashboards.export`, имеет другой `uid`: после переэкспорта старую
   плитку в Grafana удалить, иначе их две. `stale/2` и `assert_fresh!/2` покрывают и подсистемные,
   и штатные выгрузки.

   Один дашборд — `--dashboard outbox`, другой каталог — `--out` (по умолчанию
   `deploy/monitoring/grafana/dashboards`). Префикс метрик — от `otp_app` и опций плагина.
   `title` — `"<имя приложения> - <подпись дашборда>"`. Datasource, имя приложения и пороги панелей —
   из `dashboard_assigns/0`: ключ `datasource_id` (uid datasource Prometheus в Grafana) обязателен,
   `app_title` по умолчанию — `Macro.camelize(otp_app)`, пороги и их умолчания — в
   `Core.PromEx.Dashboards`.
   Выгрузку коммитят и руками не правят: после обновления core её выгружают заново.

## Имена метрик

Telemetry-события Core называются `telemetry_prefix ++ suffix`. По умолчанию префикс —
`[otp_app()]`, то есть `[:project, :outbox, :poller, :cycle]`; он нужен собственным обработчикам
telemetry приложения. Имена метрик от него не зависят: плагины `Core.*.PromEx` строят их через
`PromEx.metric_prefix(otp_app, <плагин>)`, где `otp_app` — из `use PromEx` приложения
(`project_prom_ex_outbox_poller_cycles_total`), а переопределяет его опция плагина
`metric_prefix:`. Если приложение переезжает на библиотеку с уже работающими дашбордами,
сверьтесь с ними по этим именам. Рекомендованные алерты подсистем —
`docs/rules/21-observability.md`, «Рекомендованные алерты».

У `[:outbox, :poller, :cycle]` метка `result` принимает значения `:processed` / `:retry` /
`:idle` / `:error`. `:retry` — цикл дошёл до конца, но хоть одна запись пачки не
опубликована. Дашборд, считающий пропускную способность как `result="processed"`, частично
опубликованные пачки не увидит — суммируйте по `:processed` и `:retry`, а долю неудач
берите из `outbox_poller_retry_total` / `outbox_poller_failed_total`.

Gauge `outbox_queue_count{status}` выставляется для `:new`, `:in_work` и `:failed`.
`:published` не считается намеренно: это архив, ждущий TTL, единственный статус, растущий
неограниченно, и точный счёт по нему стоит скана всей таблицы на каждый опрос метрик
(замер на 400k строк: 28–40 мс против 0,14 мс по трём частичным индексам). Про запас
опубликованных говорят `outbox_cleaner_deleted_total` и размер таблицы.

Измерения `retry` и `failed` считаются по **записям пачки**, а не по повторам доставки:
при fail-stop весь хвост после сбойной записи возвращается в очередь и попадает в `retry`
(батч из 100 с ошибкой на первой записи даёт `retry = 100`). Это «не опубликовано в этом
цикле», а не «столько раз повторяли».

Класс отказа outbox — отдельная метрика `outbox_delivery_failures_total{class, topic}`:
сбойная голова пачки, `class` — `transport` (брокер, соединение, timeout) или `record`
(кодирование, невалидная нагрузка/ключ/заголовки). `outbox_delivery_total{outcome}`
сохраняет прежние исходы `published` / `retry` / `failed`; `failed` — только record-терминал.
Окно до `:failed` — `max_attempts` × backoff и считает record-отказы: рестарт брокера в него
не входит, затянувшийся transport-отказ виден по `outbox_queue_oldest_age_seconds`
(алерт `OutboxOldestNewHigh`).

Метрики `Core.Es.PromEx` — `es_*` под префиксом PromEx (`project_prom_ex_es_projection_lag_seconds`):

| Метрика | Метки | Что это |
|---|---|---|
| `es_aggregate_load_total`, `es_aggregate_load_duration_milliseconds` | `type`, `op`, `result` | восстановление агрегата `get` / `get_decision` / `get_many` / `refresh`; `result`: `ok` / `version_mismatch` (у `get_decision` — сверка до решения) |
| `es_aggregate_fold_events` | `type`, `snapshot` | длина свёрнутого хвоста потока; `snapshot`: `hit` / `miss` / `rejected` / `off` — по ней выбирается `every:` |
| `es_snapshot_write_total`, `es_snapshot_write_duration_milliseconds` | `type`, `result` | запись снапшотов после commit; `result`: `ok` / `error` |
| `es_snapshot_write_rows_total` | `type` | записанные строки снапшотов |
| `es_personal_call_total`, `es_personal_call_duration_milliseconds` | `op`, `result` | вызовы хранилища ключей субъекта через фасад `Core.Es.Personal.Port` — и своей реализации порта; `op`: `seal` / `open` / `index` / `destroy`; `result`: `ok` / `refused` (`:subject_destroyed`) / `error` |
| `es_personal_open_total` | `outcome` | исходы расшифровки ПДн-значений: `opened` / `destroyed` / `unreadable`; меток с идентификаторами субъекта, ключа и агрегата нет |
| `es_projection_cycles_total`, `es_projection_duration_milliseconds` | `projection`, `result` | циклы читателя, включая холостые; `result`: `processed` / `idle` / `locked` / `retry` / `outdated` |
| `es_projection_events_total` | `projection` | события, прочитанные пачками |
| `es_projection_retry_total` | `projection`, `error` | отказы пачки с повтором; `error` — `ns/code` ошибки или модуль исключения |
| `es_projection_await_total`, `es_projection_await_duration_milliseconds` | `projection`, `result` | ожидание проекции; `result`: `ok` / `timeout` / `rebuilding` |
| `es_projection_signal_sent_total`, `es_projection_signal_received_total` | `repo` | сигналы чекпоинта: отправленные пачками читателей ноды и полученные её слушателем; обе серии засеваются нулём при старте слушателя, при `notifications: false` серий нет |
| `es_aggregate_process_execute_total`, `es_aggregate_process_execute_duration_milliseconds` | `type`, `mode`, `result` | команды процесса агрегата, длительность — с очередью; `result`: `ok` / `version_mismatch` / `error` / `exit` |
| `es_aggregate_process_execute_queue_milliseconds` | `type` | ожидание в очереди процесса на id (`mode="process"`) |
| `es_aggregate_process_execute_retries_total` | `type` | повторы команды после отказа записи |
| `es_aggregate_process_start_total`, `es_aggregate_process_stop_total` | `type`; у `stop` — `reason` | старт процесса на id и уход: `idle` / `error` |
| `es_projection_lag_seconds` | `projection` | отставание проекции |
| `es_projection_rebuilding` | `projection` | 1 — пересборка: строки чекпоинта нет, её версия ниже `version:` или чекпоинт ниже цели |
| `es_projection_outdated` | `projection` | 1 — версия строки чекпоинта выше `version:` кода этой ноды |
| `es_checkpoint_orphan` | `name` | по строке `es_checkpoints`: 1 — проекции с таким именем нет в списке ноды |
| `es_aggregate_processes` | `type` | процессы агрегата на id на ноде |

Отставание проекции — возраст самого раннего события её типов, которое она ещё не обработала:
первое событие каждого типа после чекпоинта (`LIMIT 1` по индексу `(тип, xid, номер)`) без
условия видимости пачки, так что событие за долгой транзакцией в отставании видно. Событий нет —
0; строки чекпоинта нет или её версия ниже `version:` — возраст первого события истории. При
пересборке отставание убывает и служит её прогрессом. Опрос — запрос на тип каждой проекции раз в
`poll_rate` на каждой ноде. `es_projection_outdated` и `es_aggregate_processes` — признаки ноды.
Серия `es_checkpoint_orphan` удалённой строки держит последнее значение до рестарта ноды.
Рекомендованные алерты — `docs/rules/22-projections.md`, «Эксплуатация»; на хранилище ключей
(`EsPersonalUnreadable`, `EsKeyStoreErrors`) — `docs/rules/21-observability.md`, «Рекомендованные
алерты».

## Трассировка

Библиотека зависит только от `opentelemetry_api`. Без установленного SDK её вызовы —
no-op: span'ы не создаются, заголовки не меняются, экспортёров и сетевых соединений
не появляется. SDK, exporter и автоинструментирование подключает потребитель.

Core закрывает то, чего не закрывает ни одна готовая интеграция, — **собственный
асинхронный транспорт**. Событие пишется в outbox внутри HTTP-запроса, публикуется
поллером через секунду в другом процессе, читается подписчиком в третьем; контекст
OTel живёт в process dictionary и сам туда не попадает. Переносит его `Core.Otel`:

Имена и структура спанов — по semantic conventions messaging (`Core.Otel.Messaging`):

| Точка | Что происходит |
|---|---|
| `Core.Es.Outbox.from_event/1` | `traceparent` текущего трейса кладётся в `headers` записи |
| `Core.Outbox.Delivery.Mq`, на сообщение | span `"create <topic>"` с родителем из записи; его контекст уходит в заголовки сообщения |
| `Core.Outbox.Delivery.Mq`, на пачку | span `"send <topic>"` (`kind: :producer`) со **ссылками** на create-спаны |
| `Core.PubSub.MqSubscriberReliable` | span `"process <topic>"` (`kind: :consumer`) с родителем из заголовков сообщения |

Собственный код потребителя, вызывающий `Core.Otel` напрямую, передаёт
`scope: <свой модуль>` — иначе его span'ы будут приписаны библиотеке.

Usecase и helper MAY нести аннотацию `@span`: `use Core.Otel.Span` ставит span над `def` и
`defp`, scope берёт из модуля функции, а имя по умолчанию — `<Модуль>.<функция>/<арность>`:

```elixir
defmodule Project.Checkout.Submit do
  use Core.Otel.Span

  @span "checkout submit"
  def run(cmd, context), do: ...
end
```

Статические атрибуты задаются в `@span`, динамические — через `Core.Otel.set_attributes/1`.
Исключения и `%Core.Error{kind: :app}` записываются на span; доменный отказ — нет.

Обязанности потребителя:

```elixir
# mix.exs
{:opentelemetry, "~> 1.5"},
{:opentelemetry_exporter, "~> 1.8"},
{:opentelemetry_phoenix, "~> 2.0"},
{:opentelemetry_ecto, "~> 1.2"},
{:opentelemetry_oban, "~> 1.1"},
```

```elixir
# ProjectApp.Application.start/2 — до старта supervision tree
OpentelemetryPhoenix.setup(adapter: :bandit)
OpentelemetryEcto.setup([:project, :infra, :dao], db_statement: :enabled)
OpentelemetryOban.setup()

# корреляция логов
:logger.add_primary_filter(:otel_trace, {&Core.Otel.LogFilter.filter/2, []})
```

```elixir
# config/config.exs
config :logger, :default_formatter, metadata: [:request_id, :trace_id, :span_id]
```

Логи в OTLP **не** уходят: экспортёр логов для BEAM не выпущен в hex
(`otel_log_handler` лежит в `opentelemetry_experimental` без экспортёра). Логи
остаются в stdout и собираются агентом (otel-collector `filelog`, Alloy, Vector);
с трейсом их связывает `trace_id` в metadata, который кладёт `Core.Otel.LogFilter`.
Метрики остаются в Prometheus через PromEx — OTel-метрики библиотека не вводит.

Пропагаторы выбирает потребитель. По умолчанию SDK ставит `[:trace_context, :baggage]`,
и тогда вместе с трейсом в строку outbox и в брокер уходит baggage целиком. Если это
нежелательно — `config :opentelemetry, text_map_propagators: [:trace_context]`.

## Разработка

```bash
make infra-up            # Postgres + RabbitMQ + Kafka (podman compose, deploy/infra)
mix test                 # тесты; :rabbit_stream и :kafka исключены по умолчанию
make test-stream         # включая тесты живого RabbitMQ Stream
make test-kafka          # включая тесты живого Kafka; образ брокера — KAFKA_IMAGE
make reference-check     # runnable reference app-crud: отдельная БД project_reference_*, без брокера
make                     # rules-check → format-check → compile → compile-no-optional → deps-clean → xref → dialyzer → test → reference-check → credo → audit
make compile-no-optional # сборка без optional-клиентов брокеров — так библиотеку видит потребитель без них
make infra-down
```

Свод правил, которым следует код библиотеки, — в `docs/rules/`: карта свода и стандарт его
оформления — `docs/rules/00-index.md`, осознанные отступления — `docs/rules/DEBT.md`,
проверка формы — `make rules-check`. Для агентов своды подключаются скиллами
`.agents/skills/*/SKILL.md`, точка входа — `AGENTS.md`.
