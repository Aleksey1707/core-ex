# 06: Reference app-es и асинхронная цепочка

**What to build:** Reference получает профиль `app-es`: event-sourced агрегат, кодек событий, outbox, детерминированную доставку подписчику, проекцию и read-after-write.

**Blocked by:** 05 — Runnable reference app-crud

**Status:** resolved

- [x] Event-sourced агрегат проходит команду, запись события и восстановление состояния.
- [x] Событие попадает в outbox и доставляется подписчику без живого брокера.
- [x] Проекция обновляет read-модель; чтение после ожидания видит записанное состояние.
- [x] Сценарий проходит путь «команда → событие/outbox → подписчик → проекция → чтение».
- [x] Golden-фикстура и проверка совместимости события подключены для reference-агрегата.
- [x] Обычный `make reference-check` остаётся детерминированным.
- [x] `make` зелёный.

## CHANGELOG

### Новое

- **Runnable reference: профиль `app-es`.** `reference/` получил второй сценарий: event-sourced
  `Project.Domain.Orders.Order` с командой `Place`, событием `order.placed`, кодеком и outbox,
  реакцию `Project.Domain.Orders.Order.Reaction.*` на `orders` (state-stored `Shipment`),
  проекцию `Order.Projection` в `order_list` и read-after-write через `wait:` в
  `Order.Client.Usecases`. Цепочка «команда → событие/outbox → подписчик → проекция → чтение»
  проходит без живого брокера: доставку гонит `Core.Outbox.Test.drain/2` тем же списком
  подписчиков, что у компонента. Golden-фикстура `order.placed.json` и тесты
  `Core.Es.EventCompatCase` / `Core.Es.ProjectionCase` подключены; `check.exs` печатает id и время
  сценария. Правка кода потребителя не требуется.

## Answer

В `reference/` добавлен профиль `app-es`: event-sourced `Order` (`Project.Domain.Orders.Order`)
с кодеком и golden-фикстурой, outbox `orders`, детерминированная доставка `Core.Outbox.Test.drain/2`
подписчику `Order.Reaction.Subscriber`, state-stored `Shipment` реакции, проекция `Order.Projection`
(`order_list`) и read-after-write по `wait:` в usecase. `check.exs` получил фазу `app-es`
(событие в `es_events`, outbox `:new` → `published`, отгрузка, `Projection.await`, чтение,
отсутствие мёртвых писем и повторной отгрузки), а выбор аддитивной миграции стал явным
(`add_inventory_note`, baseline — предыдущая версия). Тесты: решение агрегата без БД,
`Core.Es.EventCompatCase`, `Core.Es.ProjectionCase` и цепочка usecase с `await: :inline`.
Статус — `make` зелёный.
