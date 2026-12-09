# 08: Reference runtime consistency

**What to build:** `make reference-check` проверяет согласованность собранного приложения: порядок ключевых детей, `watch_list`, провайдеры PromEx, тестовые подписчики, списки старта и test overlay для всех трёх профилей.

**Blocked by:** 07 — Reference app-integration и внешний вход

**Status:** resolved

- [x] Проверяется порядок ключевых детей и штатная остановка приложения.
- [x] Списки старта, `watch_list` и провайдеры метрик согласованы в включённых и выключенных состояниях.
- [x] Тестовые подписчики берутся из той же функции, что список дерева.
- [x] Сценарии `app-crud`, `app-integration` и `app-es` входят в обычный обязательный прогон.
- [x] Отсутствие optional-клиентов подтверждается сборкой и запуском.
- [x] `make reference-check` остаётся частью полного `make`.
- [x] `make` зелёный.

## Answer

Найдены и исправлены расхождения:

1. `config/test.exs` выключает PromEx (`disabled: true`), а `ProjectApp.Application.watch_list/0`
   включал `prom_ex` безусловно: список наблюдения указывал на незапущенный процесс. Добавлен
   `ProjectApp.PromEx.enabled?/0` — читает тот же `disabled`, что `init/1`; `watch_list/0`
   фильтрует PromEx этим тумблером.
2. `ProjectApp.PromEx.plugins/0` подключал `Core.Mq.PromEx` только с `dlq_readers:`; провайдеры
   `stream_readers:` и `kafka_readers:` не были подключены. Добавлены MFA-провайдеры
   `ProjectApp.PromEx.Mq`.
3. `ProjectApp.PromEx.Mq` отдавал только читателей `ProjectIngest`; читатели деревьев контекстов
   в провайдер не попадали. `Project.Domain.Orders.Supervision` и
   `Project.Domain.Inventory.Supervision` получили объявления `stream_readers/0`,
   `kafka_readers/0`, `dlq_readers/0`; провайдер склеивает их и источник, как `watch_list/0`.
4. `Order.Reaction.Supervisor` не объявлял списки читателей для провайдера метрик; добавлены
   `stream_readers/0`, `kafka_readers/0`, `dlq_readers/0` поверх того же `opts/0`.

Что проверяет `reference/test/project_app/consistency_test.exs`:

- относительный порядок ключевых детей `ProjectApp.Supervisor` и соответствие `pid` тумблерам
  старта (`:ignore` виден как `:undefined`);
- стартующий overlay: `watch_list/0` содержит только запущенные процессы, метки и имена
  уникальны, PromEx в списке ровно при `enabled?/0`;
- чистые списки включённого/выключенного состояния (`Application.put_env/3` с восстановлением в
  `on_exit`): outbox, проекции, процесс агрегата, реакция, источник и его
  `stream_readers/kafka_readers/dlq_readers`; деревья не поднимаются;
- `ProjectApp.PromEx.plugins/0` и MFA-провайдеры MQ отдают те же списки, что деревья;
- `subscribers/0` — одна функция для дерева, провайдера и `Core.Outbox.Test.drain/2`.

Что проверяет `check.exs`: фаза «согласованность дерева, наблюдения и провайдеров» (порядок,
тумблеры, `watch_list`, провайдеры, подписчики, disabled-списки), явный итог по каждому профилю
(`app-crud`, `app-es`, `app-integration`), отсутствие optional-клиентов до и после старта,
штатная остановка с проверкой всех процессов из `watch_list`.

`make reference-check` остаётся в `Makefile default` и `.pre-commit-config.yaml` после `test`;
брокер не нужен — поднимается только Postgres.

## CHANGELOG

### Новое

- `make reference-check` проверяет согласованность собранного приложения: относительный порядок
  ключевых детей `ProjectApp.Supervisor`, `Application.watch_list/0` только для запущенных
  процессов (PromEx — по тому же тумблеру, что старт), провайдеры `Core.*.PromEx` и списки
  тестовых подписчиков. `check.exs` печатает явный итог по профилям `app-crud`, `app-es` и
  `app-integration`.
- Провайдеры `Core.Mq.PromEx` (`stream_readers:`, `kafka_readers:`, `dlq_readers:`) склеиваются из
  объявлений контекстов и деревьев `ProjectIngest`; читатели дерева реакции больше не выпадают из
  метрик.
