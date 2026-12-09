# 07: Reference app-integration и внешний вход

**What to build:** Reference получает профиль `app-integration`: fake-источник внешней системы входит через `ProjectIngest`, его формат разбирается в доменные значения, после чего вызываются usecases соответствующего bounded context.

**Blocked by:** 06 — Reference app-es и асинхронная цепочка

**Status:** resolved

- [x] Внешняя запись проходит подключение, чтение и разбор формата в границе входа.
- [x] Доменное решение выполняет usecase BC; `ProjectIngest` не меняет состояние напрямую.
- [x] Outbox и реакция используются только в цепочке, которой нужна надёжная доставка.
- [x] Ошибочная внешняя запись получает определённый исход и не маскируется под доменную ошибку агрегата.
- [x] Сценарий выполняется без живого брокера и без публичного REST.
- [x] `make reference-check` и полный `make` зелёные.

## Answer

В `reference/` добавлен профиль `app-integration`:

- `ProjectIngest` — отдельная top-level Boundary (`check: [aliases: true]`): `Errors`
  (`ns: :ingest`, коды `:invalid_record` и `:unknown_format`), `Source.Parser` (JSON-объект →
  `Order.ID`/`Order.Item`), `Source.Subscriber` (зовёт `Order.Client.Usecases.place/4`; исходы
  `:ok` / `{:skip, :duplicate}` / `{:error, _}`), `Source.Supervisor` (`enabled`, `children/0`,
  `watch_list/0`, `subscribers/0`, место `dlq_readers/0`). Вход состояние не меняет.
- `ProjectTest.SourceReader` — fake `Core.Mq.ReaderReliable` в `test/support`: `push/2`, `get/2`,
  `commit/1`, `clear/1`, `default_poll_interval_ms/0`; handle — имя процесса.
- `ProjectApp.Application` ставит источник после контекстов, `watch_list/0` включает его,
  `ProjectApp.PromEx.Mq.stream_readers/0`, `kafka_readers/0`, `dlq_readers/0` берут списки дерева
  (пустые до 10/11). В check/test источник `enabled: true` с fake-читателем, в prod-конфиге —
  `enabled: false`.
- `check.exs`: фаза `app-integration` после `app-es` — валидная запись → заказ, `order.placed`, outbox
  → `drain` реакции → `Shipment` → проекция/чтение; невалидная запись → `{:reject, %Error{ns: :ingest}}`
  и `:error` цикла (повтор без DLQ), outbox не растёт. После остановки приложения процессов источника
  нет.
- Тесты: парсер (valid/invalid), подписчик через fake reader (создание, дубль `:skip`, отказ
  `:ingest`), дерево и выключенный компонент; subscriber/supervisor — `async: false`.

Отступление от решения оркестратора: в `ProjectIngest` `deps` — только `Project.Domain.Orders`.
Свод `docs/rules/app/10-architecture.md` («Boundary») запрещает `Project.Infra` в `deps` входа и
требует не тянуть профили кодека (`Project.Codec`): чужой формат разбирает сам вход, а `repo:`
деревьев приходит опцией конфигурации (для DLQ в 11).

## CHANGELOG

### Новое

- `reference/`: профиль `app-integration` — граница входа `ProjectIngest` с разбором JSON-формата
  внешней системы в доменные значения и вызовом usecases заказов, fake-читатель
  `ProjectTest.SourceReader`, исход отказа `{:reject, %Error{ns: :ingest}}` без маскировки под
  доменную ошибку агрегата; outbox и реакция — только в цепочке надёжной доставки, без живого
  брокера и публичного REST. DLQ-читатели заложены местом (`dlq_readers/0`).
