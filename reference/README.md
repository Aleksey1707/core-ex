# Runnable reference

Отдельный Mix-проект `ProjectApp` — настоящее OTP-приложение на `Core`, а не расширение
синтетической фикстуры `fixtures/consumer`. Он показывает полную сборку потребителя:
`Project.Infra.DAO`, делегирующие миграции, `ProjectApp.Application`, `ProjectApp.Release`,
PromEx и тестовый overlay.

Приложение подключено к библиотеке path-зависимостью `{:core, path: ".."}` и собирается в своём
`_build` с общим `../mix.lock`.

## Карта ролей

- **Доменное решение** — правила модели без I/O: `Item.new/1` и `Item.rename/2`
  (`lib/project/domain/inventory/item.ex`), `Order.decide/2`
  (`lib/project/domain/orders/order.ex`).
- **Usecase** — транзакция, persist и вызов решения: `lib/project/domain/inventory/item/client/usecases.ex`,
  `lib/project/domain/orders/order/client/usecases.ex`.
- **Репозиторий** — I/O и mapping: `lib/project/domain/inventory/item/repo/pg.ex`,
  каноническая схема `lib/project/domain/inventory/item/schema.ex`, общие `Specs`
  `lib/project/domain/inventory/item/specs.ex`, `lib/project/domain/inventory/item/read_repo/pg.ex`.
- **Исходящий адаптер** — wire mapping без выбора, сортировки и фильтрации:
  `lib/project_ingest/source/parser.ex`; подписчики — прикладное отображение реакции:
  `lib/project_ingest/source/subscriber.ex`, `lib/project_ingest/dlq/subscriber.ex`,
  `lib/project/domain/orders/order/reaction/subscriber.ex`.

## Профили

`reference/` растёт сценариями трёх профилей:

| Профиль | Что показывает | Статус |
|---|---|---|
| `app-crud` | state-stored `Inventory.Item` без событий, каноническая схема и `Specs` таблицы для write и read, `Project.Authz.Stub`, выключенные outbox и проекции | реализован |
| `app-es` | event-sourced `Order`, событие `order.placed` и outbox, реакция `Shipment`, проекция `order_list`, read-after-write, golden-фикстура события | реализован |
| `app-integration` | внешний вход через `ProjectIngest`: fake-источник, разбор формата, Postgres DLQ входа, возврат записи release-задачей и перечитывание тем же обработчиком | реализован |

Общий каркас (`ProjectApp`, DAO, кодек, миграции, release-задачи, overlay) остаётся тем же.
Норма состава каждого профиля — `deps/core/docs/rules/app/24-profiles.md`; каждый профиль
исполняется своей фазой `check.exs` — `app-crud`, `app-es`, `app-integration` плюс `postgres dlq`.

## Запуск

```bash
make reference-check    # из корня библиотеки: сборка, тесты и runtime-приёмка
make reference-stream   # tagged-прогон RabbitMQ Stream на живом брокере
make reference-kafka    # tagged-прогон Kafka на живом брокере
make reference-dlq      # tagged-прогон Postgres DLQ на живом RabbitMQ Stream
make reference-cluster  # tagged-прогон cluster-контракта outbox без брокера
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
make reference-dlq      # MIX_ENV=stream; Postgres DLQ входа поверх живого RabbitMQ Stream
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

Сценарии используют те же публичные адаптеры и конфигурацию `ProjectIngest`, что приложение.
Postgres DLQ проверяется детерминированно в `make reference-check` и повторно на живом
источнике целью `make reference-dlq`; cluster — отдельный прогон `make reference-cluster`
(раздел «Cluster outbox»).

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
- release-задачи `outbox_requeue/1`, `outbox_republish_since/1`, `dlq_requeue/1` на пустых
  таблицах при старте и повторно на непустых: синтетическая `:failed`-запись возвращается в
  `:new`, а события `order.placed` переопубликовываются в outbox топика `orders`;
- старт и штатную остановку `ProjectApp.Supervisor`, ключевые дети и порядок; корни
  `ProjectIngest.Source.Supervisor` и `ProjectIngest.Dlq.Supervisor` — самостоятельные дети
  дерева, выключенный корень виден в `which_children/1` с `pid: :undefined`;
- overlay: `Core.Outbox.Supervisor` и `Core.Es.Projection.Supervisor` выключены
  (`await: :inline`), процесс `Order.Process` выключен, корень реакции отдаёт `:ignore`,
  `watch_list/0` пуст у выключенных деревьев, выбрана `Project.Authz.Stub` с реестром
  `ProjectApp.authz_ns/0`, `ProjectApp.PromEx.plugins/0` собирается;
- сценарий `app-crud`: `create → get` через `ReadRepo` по канонической схеме → `rename → get`;
- сценарий `app-es`: `Order.Process.execute` (inline) → `order.placed` в `es_events` и outbox
  `:new` → `Core.Outbox.Test.drain` → `Shipment` → `Order.Projection.await` → `Order.ReadRepo.get`;
  повторный `drain` не заводит вторую отгрузку, мёртвых писем нет; сценарий печатает id и время;
- сценарий `app-integration`: fake-читатель `ProjectTest.SourceReader` → `ProjectIngest.Source.Parser`
  разбирает JSON внешней системы в `Order.ID`/`Order.Item` → usecase `Order.Client.Usecases.place/4`
  → событие и outbox → `drain` реакции → `Shipment` → проекция и чтение; невалидная запись даёт
  `{:reject, %Error{ns: :ingest}}`, уходит в Postgres DLQ и не становится доменной ошибкой
  агрегата; сценарий печатает id и код отказа;
- Postgres DLQ: отклонение с причиной и позицией источника, возврат release-задачей, повторный
  отказ и успешное перечитывание, gauge `mq_dlq_reader_pending` — раздел «Postgres DLQ»;
- failover outbox: остановка старого владельца, продолжение новым без `requeue`, порядок,
  единственность поллера и измеренный RTO — раздел «Failover outbox».

`check.exs` — это исполняемая приёмка контракта, а не тест домена: доменные тесты лежат в
`test/` и идут обычным `mix test`.

## Postgres DLQ

Вход внешней системы не владеет её топиком, поэтому отклонённая запись не может уйти в
`<topic>.dlq` брокера: она становится строкой `mq_dlq` в базе приложения
(`docs/rules/app/14-events-outbox.md`, «DLQ в Postgres»).

- `ProjectIngest.Source.Supervisor` передаёт дереву источника
  `dlq_writer: {Core.Mq.Dlq.Writer, repo: ..., subscriber_name: ...}`; `repo:` приходит опцией
  компонента из `config/config.exs`, а не литералом во входе
  (`docs/rules/app/10-architecture.md`, «Публичность модулей и границы контекстов»).
  Отказ `from_message`/`on_message`
  (`{:reject, %Error{ns: :ingest}}`) сразу пишет строку `dead` с причиной `rejected`, текстом
  ошибки, телом исходной записи и позицией источника (`Core.Mq.Position`) и коммитит сообщение
  в источнике.
- `ProjectIngest.Dlq.Supervisor` — отдельный корень перечитывания: `Core.Mq.Dlq.Reader` на том
  же топике и с тем же `subscriber_name:`, те же `from_message`/`on_message`, но свой процесс
  подписчика и свой `dlq_writer` для повторного отказа. Повторный отказ пишет новую строку
  `dead`, а прежняя становится `processed`.
- Возврат выполняет только release-задача `ProjectApp.Release.dlq_requeue/1`
  (`Core.Mq.Dlq.Release.requeue/2`) — не ручной `UPDATE`; из корня приложения то же делает
  `mix mq.dlq.requeue --topic ingest.orders`.
- `ProjectApp.PromEx.Mq.dlq_readers/0` отдаёт читателей дерева перечитывания в
  `dlq_readers:` плагина `Core.Mq.PromEx`: gauge `mq_dlq_reader_pending` публикуется для
  живого `Core.Mq.Dlq.Reader`.

Фаза `check.exs` «postgres dlq: отклонение, возврат и перечитывание»:

1. чистит `mq_dlq` по namespace подписчика входа (только `project_reference_check`);
2. кладёт в fake-источник невалидную запись с позицией `{partition: 2, offset: 41}` и гоняет
   `run_once` источника: результат `:dlq`, строка `dead`, `reason = "rejected"`, `error` —
   цепочка ошибки `:ingest` (не каталога агрегата), позиция и тело сохранены;
3. возвращает запись `ProjectApp.Release.dlq_requeue({:topic, "ingest.orders"})` → `requeued`;
4. прогоняет `run_once` подписчика DLQ: тот же обработчик снова отклоняет запись, прежняя строка
   становится `processed`, новая — `dead` (позиция переживает перечитывание);
5. кладёт в `mq_dlq` валидную запись через `Core.Mq.Dlq.Writer.put/2` с `x-dlq-reason: rejected`,
   возвращает её release-задачей по `id` и перечитывает подписчиком DLQ: заказ создан, строка
   `processed`, проекция и чтение сходятся;
6. прикладывает telemetry-обработчик к `[:prom_ex, :plugin, :mq, :dlq_reader, :pending]` и зовёт
   `Core.Mq.PromEx.execute_dlq_reader_metrics/1`: список `dlq_readers` непуст и совпадает с
   деревом, событие `pending` опубликовано.

Живой повтор — `make reference-dlq`: `MIX_ENV=stream`, `check.exs --tag dlq`. Невалидная запись
публикуется `Core.Mq.Stream.Writer`, живой `Core.Mq.Stream.Reader` источника пишет `dead` с
позицией брокера, release-задача возвращает её, а дерево перечитывания в фоне снова отклоняет и
пишет новую строку. Обычный `make reference-check` остаётся детерминированным на fake-читателе:
фоновый опрос дерева DLQ в тестовом overlay выключен, цикл гоняется явным `run_once/1`.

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

## Cluster outbox

`make reference-cluster` (`MIX_ENV=check`, без брокера) гоняет `check.exs --tag cluster` —
cluster-контракт `Core.Outbox.Supervisor` без leader election
(`docs/rules/app/14-events-outbox.md`, «Единственность поллера»):

1. включённая очередь с `cluster_query: "reference.internal"` без `allow_cluster` падает
   `ArgumentError` с текстом про `allow_cluster` — две ноды не поднимут поллеры;
2. с `allow_cluster: true` дерево стартует, а в лог уходит `warning` о порядке доставки между
   нодами (сценарий перехватывает его `ExUnit.CaptureLog`);
3. второй `start_link/1` на ноде возвращает `{:error, {:already_started, pid}}`;
4. после `Supervisor.stop/1` супервизор, поллер, writer и cleaner не зарегистрированы.

Цель не входит в `default`; обычный `make reference-check` не меняется.
