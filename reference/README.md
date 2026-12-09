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

## Tagged-прогоны брокеров

Живой RabbitMQ Stream и Kafka проверяются отдельными целями — обычный `make` их не запускает:

```bash
make reference-stream   # MIX_ENV=stream; RabbitMQ Stream, RABBIT_STREAM_PORT (по умолчанию 5553)
make reference-kafka    # MIX_ENV=kafka; Kafka, KAFKA_PORT (по умолчанию 9093)
```

Цель поднимает нужный сервис из `deploy/infra/compose.yml` (при `DOCKER=true` — no-op: инфраструктуру
поднимает внешний прогон), тянет tagged-зависимость (`rabbitmq_stream`/`brod`), пересоздаёт
отдельную БД и запускает `check.exs --tag rabbit_stream|kafka`. В tagged-окружении:

- дерево `ProjectApp.Application` поднимает соединение Stream (`Core.Mq.Stream.Connection`) или
  клиента `:brod` (`:project_reference_kafka`) перед `ProjectIngest.Source.Supervisor`;
- внешняя запись публикуется публичным адаптером: `Core.Mq.Stream.Writer.put/2` (создаёт stream)
  или `Core.Mq.Kafka.Writer.put/2`; для Kafka топик `ingest.orders` создаётся одной партицией до
  старта приложения (автосоздание в compose выключено);
- живой `Core.Mq.Stream.Reader`/`Core.Mq.Kafka.Reader` источника создаёт заказ, check ждёт событие
  `order.placed` с пределом, прогоняет проекцию и читает `Order.ReadRepo`;
- списки `ProjectApp.PromEx.Mq.stream_readers/0`/`kafka_readers/0` непусты и совпадают с деревом
  источника, читателей другого брокера в сборке нет.

Сценарии используют те же публичные адаптеры и конфигурацию `ProjectIngest`, что приложение;
Postgres DLQ и cluster — расширения 11 и отдельные прогоны.

## Базы

Reference использует только свои БД:

| Окружение | База | Пул |
|---|---|---|
| `test` | `project_reference_test` | `Ecto.Adapters.SQL.Sandbox` |
| `check` | `project_reference_check` | обычный |
| `stream` | `project_reference_stream` | обычный |
| `kafka` | `project_reference_kafka` | обычный |

`check.exs` сам дропает и создаёт БД текущего окружения; `project_reference_test`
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
  id и код отказа;
- failover outbox: остановка старого владельца, продолжение новым без `requeue`, порядок,
  единственность поллера и измеренный RTO — раздел «Failover outbox».

`check.exs` — это исполняемая приёмка контракта, а не тест домена: доменные тесты лежат в
`test/` и идут обычным `mix test`.

## Failover outbox

Фаза `check.exs` «failover outbox: перенос активного поллера» исполняет ручной перенос по
runbook (`docs/rules/app/14-events-outbox.md`, «Ручной failover поллера») без лидер-элекции:

1. из `outbox` удаляются прежние записи топика `reference.failover` и вставляются 6 новых с
   `seq` 1…6 и возрастающим `created_at`;
2. поднимается «старый владелец» `Core.Outbox.Supervisor` (`enabled: true`,
   `cluster_query: nil`, `batch_size: 2`, `idle_min_ms: 10`, `poll_interval_ms: 50`,
   `lock_duration_seconds: 1`, `max_attempts: 10`, `published_ttl_seconds: 3600`,
   `cleaner_interval_ms: 3_600_000`) с writer'ом `ProjectTest.OutboxWriter`: брокера нет,
   опубликованные сообщения приходят владельцу;
3. после первой публикации дерево останавливается (`Supervisor.stop/1`), `t0` — момент
   остановки; writer старого владельца задерживает ответ на пачку, чтобы старый поллер не
   забрал очередь целиком;
4. поднимается «новый владелец» с тем же именем и новым writer-процессом; время до его первой
   публикации — RTO;
5. проверяются непрерывный порядок `seq` 1…6 без пропусков и повторов, `:failed == 0`,
   `attempts == 0` и пустые `errors` (значит, `requeue` не вызывался), второй
   `Core.Outbox.Supervisor.start_link/1` → `{:error, {:already_started, _}}` (активный поллер
   один), а после остановки дерева writer, poller и cleaner завершены.

Измерено 2026-12-09, три прогона подряд: **RTO = 14–15 мс** (15, 15, 14) при 6 записях,
`old_published=2`, `new_published=4`, `batch_size: 2`, `idle_min_ms: 10`,
`poll_interval_ms: 50`, `lock_duration_seconds: 1`, на локальной
`project_reference_check` (Postgres из `deploy/infra`). Значение — факт этого сценария, а не
универсальный порог: порог RTO принадлежит приложению.

Сценарий падает с явным сообщением, если RTO превысил 5 000 мс или нарушен порядок: тогда
ручного переноса недостаточно и нужно отдельное решение о lease/leader election с fencing.
