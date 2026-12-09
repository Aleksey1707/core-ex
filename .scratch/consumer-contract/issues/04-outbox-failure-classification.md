# 04: Классификация отказов outbox

**What to build:** Outbox различает отказ транспорта и неотправляемую запись. Отказ брокера не расходует обычный предел попыток записи; record-отказ увеличивает попытки, соблюдает fail-stop и доходит до `:failed`.

**Blocked by:** 01 — Плейсхолдеры Project и ProjectApp

**Status:** resolved

- [x] Transport-отказ оставляет запись доступной, не увеличивает `attempts` и переводит цикл в backoff.
- [x] Record-отказ увеличивает `attempts`, соблюдает `max_attempts` и переводит запись в `:failed`.
- [x] Fail-stop сохранён: запись после сбойной не публикуется раньше неё; хвост возвращается в очередь.
- [x] Класс отказа доступен в логе и/или telemetry; существующие имена метрик и алертов не изменены.
- [x] `max_attempts` и окно до `:failed` описаны в новых терминах; CHANGELOG содержит «было → стало».
- [x] Решение об изменённом контракте доставки зафиксировано в ADR или обновлении существующего ADR.
- [x] Тесты существующего outbox seam и полный `make` зелёные.

## Answer

Сделан `%Core.Outbox.Delivery.Failure{class: :transport | :record, error: %Error{}}`;
`Delivery.publish/2` и `publish_many/2` возвращают его. `Delivery.Mq` классифицирует ошибки
кодирования/неотправляемые коды writer'а как `:record`, остальные отказы writer'а — как
`:transport`; при провале публикации префикса приоритет остаётся за ошибкой writer'а.
`Poller` принимает legacy `%Error{}` как `:record` и применяет fail-stop:
transport — `requeue` головы и хвоста без `attempts`, record — `record_failure` головы
(`attempts` +1, `:failed` по `max_attempts`), хвост — `requeue`.

`attempts` инкрементит только `Record.record_failure/4`; `Record.reserve/4`, `requeue/release`
и exit цикла счётчик не меняют. Poison-строка остаётся SQL-инкрементом и сразу `:failed`.
Класс виден в логе (`class=transport|record`, префикс `"Outbox окончательно провален"`
сохранён), telemetry `[:outbox, :delivery, :failure]` и метрике
`outbox_delivery_failures_total{class, topic}`; старые имена событий, метрик и алертов не
менялись. Обновлены свод (`14-events-outbox.md`, app-свод, `21-observability.md`, `DEBT.md`),
README, ADR-0107 и ADR-0002/0003. Тесты: `record_test`, `repo/pg_test`, `delivery/mq_test`,
`poller_test`, `prom_ex_test` — transport/record/fail-stop/attempts/telemetry/legacy.
CHANGELOG-пункт — ниже (файл волны не правился).

## CHANGELOG

### Ломающие изменения контракта

- **Доставка outbox различает transport- и record-отказ.** `Core.Outbox.Delivery.publish/2`
  и `publish_many/2` возвращают `%Core.Outbox.Delivery.Failure{class: :transport | :record,
  error: %Core.Error{}}`. Было: `{:error, index, %Error{}}` → стало:
  `{:error, index, %Failure{class: ..., error: %Error{}}}` (у `publish/2` —
  `{:error, %Failure{}}`). `Poller` принимает и старую форму `%Error{}` как `:record`:
  прежняя семантика сохраняется, transport-защиты у такой реализации нет. Потребителю с
  собственным `Delivery` вернуть `%Failure{}` из `publish`/`publish_many`; `Delivery.Mq`
  классифицирует из коробки. Решение — ADR-0107.

- **`Record.reserve/4` больше не инкрементит `attempts`, `record_failure/4` инкрементит.**
  Было: одна резервация — одна попытка, любой отказ расходовал `max_attempts`. Стало:
  `attempts` считает record-отказы (кодирование, невалидная нагрузка/ключ/заголовки);
  transport-отказ, `requeue`/`release` и падение цикла до `save_results` счётчик не меняют.
  Окно до `:failed` — `max_attempts` × backoff record-отказов, рестарт брокера в него больше
  не входит. Старые строки с `attempts`, накопленными transport-отказами, не мигрируются:
  первое окно после обновления может быть короче.

- **Смысл `outbox_delivery_total{outcome="failed"}` и `outbox_poller_failed_total` сужен до
  record-терминала; `errors` строки содержит только record-отказы.** Имена событий, метрик и
  алертов не менялись; transport-причина — лог `class=transport` и telemetry.
  `OutboxFailedDelivery` — record-терминал, затянувшийся transport-отказ ловит
  `OutboxOldestNewHigh`.

### Новое

- **Класс отказа outbox в telemetry и метрике.** Событие `[:outbox, :delivery, :failure]`
  (`%{count: 1}`, metadata `%{class, topic}`) на сбойную голову пачки и counter
  `outbox_delivery_failures_total{class, topic}` (`class`: `transport` / `record`). Лог
  доставки несёт `class=transport|record`; префикс `"Outbox окончательно провален"` сохранён.
