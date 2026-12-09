# Runnable reference

Отдельный Mix-проект `ProjectApp` — настоящее OTP-приложение на `Core`, а не расширение
синтетической фикстуры `fixtures/consumer`. Он показывает полную сборку потребителя:
`Project.Infra.DAO`, делегирующие миграции, `ProjectApp.Application`, `ProjectApp.Release`,
PromEx и тестовый overlay.

Приложение подключено к библиотеке path-зависимостью `{:core, path: ".."}` и собирается в своём
`_build` с общим `../mix.lock`.

## Профили

`reference/` растёт сценариями трёх профилей:

| Профиль | Что показывает | Статус |
|---|---|---|
| `app-crud` | state-stored `Inventory.Item` без событий, своя read-схема над его таблицей, `Project.Authz.Stub`, выключенные outbox и проекции | реализован |
| `app-es` | event-sourced `Order`, событие `order.placed` и outbox, реакция `Shipment`, проекция `order_list`, read-after-write, golden-фикстура события | реализован |
| `app-integration` | внешний вход через `ProjectIngest`: fake-источник, разбор формата, отказ входа без живого брокера; Postgres DLQ — расширение 11 | реализован |

Общий каркас (`ProjectApp`, DAO, кодек, миграции, release-задачи, overlay) остаётся тем же.

## Запуск

```bash
make reference-check    # из корня библиотеки: сборка, тесты и runtime-приёмка
make reference-db       # только Postgres (podman compose); при DOCKER=true — no-op
```

`make reference-check` не требует брокера:

1. `MIX_ENV=check mix compile --no-optional-deps --warnings-as-errors` — сборка без клиентов
   RabbitMQ Stream и Kafka;
2. `boundary_lint --consumer lib` и `spec_lint` над `lib/`;
3. `MIX_ENV=test mix test --no-start` — сценарии `Item.Client.Usecases` и `Order.Client.Usecases`
   на sandbox, golden-фикстура события и тест проекции; проверка отсутствия optional-клиентов;
4. `MIX_ENV=check mix run --no-start --no-compile check.exs` — runtime-приёмка на отдельной БД.

## Базы

Reference использует только свои БД:

| Окружение | База | Пул |
|---|---|---|
| `test` | `project_reference_test` | `Ecto.Adapters.SQL.Sandbox` |
| `check` | `project_reference_check` | обычный |

`check.exs` сам дропает и создаёт `project_reference_check`; `project_reference_test`
пересоздаётся Make-целью перед `mix test`. `core_test*` reference не трогает.

## Что проверяет `check.exs`

- отсутствие optional-клиентов брокеров;
- чистую установку: `ProjectApp.Release.migrate/0`, таблицы `outbox`, `es_*`, `mq_*` и
  `inventory_items` (делегирующие миграции библиотеки накатываются на настоящую БД);
- установку с ожидающей аддитивной миграцией: базовая версия → `Release.migrate/0` → новая
  колонка; `Release.rollback/1` и повторный `Release.migrate/0`;
- release-задачи `outbox_requeue/1`, `outbox_republish_since/1`, `dlq_requeue/1`;
- старт и штатную остановку `ProjectApp.Supervisor`, ключевые дети и порядок;
- overlay: `Core.Outbox.Supervisor` и `Core.Es.Projection.Supervisor` выключены, процесс
  `Order.Process` выключен, дерево реакции не поднимается, `watch_list/0` пуст у выключенных
  деревьев, выбрана `Project.Authz.Stub`, `ProjectApp.PromEx.plugins/0` собирается;
- сценарий `app-crud`: `create → get` через read-схему → `rename → get`;
- сценарий `app-es`: `Order.Process.execute` (inline) → `order.placed` в `es_events` и outbox
  `:new` → `Core.Outbox.Test.drain` → `Shipment` → `Order.Projection.await` → `Order.ReadRepo.get`;
  повторный `drain` не заводит вторую отгрузку, мёртвых писем нет; сценарий печатает id и время;
- сценарий `app-integration`: fake-читатель `ProjectTest.SourceReader` → `ProjectIngest.Source.Parser`
  разбирает JSON внешней системы в `Order.ID`/`Order.Item` → usecase `Order.Client.Usecases.place/4`
  → событие и outbox → `drain` реакции → `Shipment` → проекция и чтение; невалидная запись даёт
  `{:reject, %Error{ns: :ingest}}` и исход повтора, а не доменную ошибку агрегата; сценарий печатает
  id и код отказа.

`check.exs` — это исполняемая приёмка контракта, а не тест домена: доменные тесты лежат в
`test/` и идут обычным `mix test`.
