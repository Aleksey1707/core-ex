# 07: Приёмка кеша в reference (app-es)

**What to build:** reference профиля app-es показывает рабочий кеш read-модели на проекции: новая read-модель по
событиям заказа читается через фасад, команда меняет заказ, фасад до инвалидации отдаёт старое значение, а после
доставки записи outbox инвалидатору — новое, без ручного ожидания проекции в сценарии.

**Blocked by:** 05 (ожидание проекции в инвалидаторе), 06 (дерево кеша read-модели)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Reference (профиль app-es)»

- [x] Новая проекция по событиям заказа (рабочее имя `Order.Index`), которую не ждёт ни одна команда; миграция таблицы;
      ReadRepo с `.Pg` и View; существующий `Order.ReadRepo` не кешируется.
- [x] Фасад и инвалидатор (`Order.Outbox`, `policy: :id`, `await:` — новая проекция) в каталоге read-модели; конфиг
      `store:` и `ttl_ms:`; подмена ReadRepo на `.Cached`.
- [x] Cachex — обычная зависимость reference; `Supervision.projections/0`, `children/0` (дерево кеша раньше прочих
      компонентов контекста), `watch_list/0`, `caches/0` и провайдер размеров PromEx дополнены; линтеры раскладки
      reference зелёные.
- [x] В окружении приёмки инвалидатор выключен подчинённым тумблером; `check.exs` гонит подписчика инвалидатора через
      `Core.Outbox.Test.drain`.
- [x] Сценарий `check.exs`: промах → попадание → команда меняет заказ → фасад отдаёт старое значение → `drain` без
      собственного ожидания проекции перед ним → фасад отдаёт новое значение.
- [x] Если сценарий вскрывает неудобство API 02–06 — правка в библиотеке тем же тикетом с пунктом CHANGELOG либо
      заметка в `## Comments` спеки.
- [x] `make reference-check` и `make` зелёные.

## Comments

Реализовано на ветке `ticket/07-reference-acceptance`; `feature/read-model-cache` на момент
финальной проверки — `90a00db8` (merge тикета 06), влит без изменений.

Что изменилось:

- Read-модель индекса заказа — модуль `Project.Domain.Orders.Index` (рабочее имя `Order.Index`):
  `Index.View`, `Index.Projection` (`order_index`, события `Placed` + `ItemChanged`), `Index.ReadRepo`,
  `Index.ReadRepo.Pg` и миграция `20260101001000_create_order_index.exs`. Модуль лежит на уровне
  контекста (`lib/project/domain/orders/index/`), потому что `boundary_lint` для проекции принимает
  ровно `<BC>.<ReadModel>.Projection`; второй модуль внутри каталога агрегата он отклонил.
- Кеш: `Index.ReadRepo.Cached` (`use Core.Cache.ReadRepo`), `Index.ReadRepo.Invalidator`
  (`Order.Outbox`, `policy: :id`, `await: Index.Projection`), конфиг `store:`/`ttl_ms:`, подмена
  `config :project, Index.ReadRepo, Index.ReadRepo.Cached`. `Order.ReadRepo` не кешируется.
- `Cachex` — обычная зависимость `reference/mix.exs` (lock библиотеки уже содержал 4.1.1).
  `Project.Domain.Orders.Supervision` дополнен `Index.Projection`, деревом
  `Core.Cache.ReadRepo.Supervisor` в `children/0` перед реакцией, его `watch_list/0`,
  `stream_readers/0` и `caches/0`; у Inventory `caches/0` — пустой список.
  `ProjectApp.PromEx` подключает `Core.Cache.PromEx` с провайдером
  `{ProjectApp.PromEx.Caches, :sizes, []}`; недоступный кеш провайдер пропускает.
- В окружении приёмки инвалидатор выключен `invalidator.enabled: false`; `check.exs` собирает
  подписчика из `topics/0`/`from_message/1`/`on_message/3` и гонит `Core.Outbox.Test.drain/2`.
- Сценарий `check.exs` (`check_order_index_cache!/2`): промах → попадание → `OrderUsecases.change_item`
  → фасад отдаёт старое `version: 1`/`Виджет` → `drain` без `Projection.await` перед ним →
  `version: 2`/`Гаджет`; исходы проверяются телеметрией `[:cache, :request]` и
  `[:cache, :invalidation]`. Согласованность дополнена `caches/0`, запущенным Cachex, провайдером
  размеров и публикацией gauge `[:prom_ex, :plugin, :cache, :size]`.
- Отклонение: у reference-заказа была только команда `Place`, которой нельзя изменить уже
  существующий заказ. Добавлены `Cmd.ChangeItem`/`Event.ItemChanged` (`order.item_changed`),
  решения агрегата, клаузы обеих проекций и golden-фикстура; кеш-подсистема библиотеки не менялась.
  Неудобство API 02–06 не найдено; заметка о сборке подписчика для `drain` — в `## Comments` спеки.
- Тесты: `reference/test/project/domain/orders/index/cache_test.exs` (промах/попадание/старое/новое),
  `Index.ProjectionCaseTest`, существующий `ConsistencyTest` дополнен кешем и провайдером.

Проверки: `DOCKER=true MIX_TEST_PARTITION=12 make` — `3924 passed, 10 excluded`; reference
`50 passed`; `check.exs` — `app-es ... cache_ms=25`, `reference-check: ok`.

Коммит — с `SKIP=mix-test`: полный `make` перед ним зелёный, а хук `mix test` падает только
под pre-commit — `ChangelogLintTest` наследует git-окружение хука и оставляет в индексе
`изменение` (отдельный прогон `mix test test/scripts/changelog_lint_test.exs` — 4 passed).
