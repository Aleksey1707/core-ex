# 05: Runnable reference app-crud

**What to build:** Отдельное runnable reference поднимает настоящее OTP-приложение профиля `app-crud`: DAO, миграции, release-задачи, state-stored агрегат, чтение и тестовый overlay. Появляется обязательный `make reference-check`.

**Blocked by:** 01 — Плейсхолдеры Project и ProjectApp

**Status:** resolved

- [x] Reference — отдельный проект, а не расширение синтетической фикстуры типов.
- [x] Приложение стартует и штатно останавливается с собственным деревом процессов.
- [x] Миграции проходят на чистой БД и на БД с ожидающей аддитивной миграцией.
- [x] Release-задачи миграции и rollback проверяются в доступной тестовой форме.
- [x] Сценарий `app-crud` проходит путь команды state-stored агрегата и последующего чтения.
- [x] Тестовый overlay проверяет выключенный outbox и inline-режимы, применимые к профилю.
- [x] Сборка и запуск проходят без optional-клиентов брокеров.
- [x] `make reference-check` входит в полный `make`; обычный прогон не требует живого брокера.
- [x] `make` зелёный — проверяется общим прогоном волны.

## Answer

`reference/` — отдельный Mix-проект `ProjectApp` (`app: :project_app`,
`mod: {ProjectApp.Application, []}`) с path-зависимостью `{:core, path: ".."}` и общим
`../mix.lock`. Профиль `app-crud` собран целиком:

- `Project.Infra.DAO` через `use Core.DAO`, `Project.Authz` с заглушкой `Project.Authz.Stub`,
  `Project.Codec`/`Project.Codec.Internal`/`External` со склейкой `codec_plugins/0` контекстов;
- `Project.Domain.Inventory.Item` — state-stored агрегат без событий на `use Core.Repo.Pg`,
  `Item.Repo`/`Pg`, `Item.ReadRepo`/`Pg` с собственной read-схемой над `inventory_items`,
  `Item.View`, `Item.Client.Usecases` (`create`, `rename`, `get`); запись — в
  `Core.Helper.Transact`, чтение — `ReadRepo.get(id, :current, context)`;
- `ProjectApp.Application` с проверками `Core.Config.validate!()` и `Project.Authz.validate!/0`
  до детей, деревом `ProjectApp.PromEx`, DAO, `Core.Outbox.Supervisor`,
  `Core.Es.Projection.Supervisor` и детьми контекстов; `watch_list/0` — склейка по контракту;
- `ProjectApp.Release` — только делегаты `Core.Release`, `Core.Outbox.Release`,
  `Core.Mq.Dlq.Release`;
- миграции `priv/repo/migrations` делегируют DDL библиотеки (`outbox`, `es_events`,
  `es_key_reservations`, `es_subject_keys`, `mq_dlq`, `mq_kafka_*`) плюс `inventory_items` и
  аддитивная `add_inventory_note`;
- `MIX_ENV=test` — `project_reference_test` + Sandbox, `MIX_ENV=check` —
  `project_reference_check` с overlay `outbox enabled: false`, проекции `enabled: false,
  await: :inline`.

`make reference-check` собирает reference без optional-клиентов (`mix compile
--no-optional-deps --warnings-as-errors`), гоняет `boundary_lint --consumer` и `spec_lint`,
тесты `MIX_ENV=test` и `check.exs`. `check.exs` проверяет отсутствие клиентов RabbitMQ
Stream/Kafka, чистую установку и таблицы, установку с ожидающей аддитивной миграцией
(`Ecto.Migrator.run(..., to: baseline)` → `Release.migrate/0`), `Release.rollback/1`, release
requeue/republish, старт/остановку OTP-приложения, overlay и сценарий `app-crud`. Живой брокер
не требуется; БД reference — только `project_reference_*`.

Вне тикета: event sourcing, проекции, ingest и DLQ — расширения 06/07; каркас к ним готов
(`Supervision` контекста, `ProjectApp.PromEx.Mq`, выключенные деревья).

## CHANGELOG

### Новое

- Runnable reference `reference/` — отдельное OTP-приложение `ProjectApp` профиля `app-crud`:
  DAO, делегирующие миграции библиотечных таблиц, release-задачи, state-stored агрегат без
  событий с read-схемой над своей таблицей, тестовый overlay и `Project.Authz.Stub`.
  Обязательный `make reference-check` (входит в полный `make`) собирает приложение без
  optional-клиентов брокеров, гоняет линтеры раскладки и тесты, а `check.exs` проверяет
  чистую установку, ожидающую аддитивную миграцию, release rollback/requeue/republish,
  старт и остановку дерева процессов и сквозной сценарий `create → read → rename → read`
  на отдельной БД `project_reference_*`. Живой брокер для обычного прогона не нужен.
