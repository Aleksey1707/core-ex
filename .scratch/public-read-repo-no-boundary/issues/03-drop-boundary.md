# 03: Отказ от Boundary и правка bc-index

**What to build:** Из app-свода и пайплайна приложения убирается обязательный `Boundary`: нет зависимости, компилятора `[:boundary]`, `use Boundary` с `deps`/`exports`/`check`/`dirty_xrefs`/`classify_to`, тестовой границы `ProjectTest`. Модуль-оглавление контекста остаётся без `use Boundary` и по-прежнему объявляет плагины кодека и пространства разрешений. `boundary_lint` не расширяется: из существующего правила `bc-index` снимается только требование `use Boundary`, а направление контекстов, публичность модулей, циклы и ссылки точек входа на `ReadRepo`/`Repo` держит ревью. Принятая потеря автоматической проверки и отсутствие новых правил зафиксированы явно.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Публичный ReadRepo, Resolver без Query и отказ от Boundary](../spec.md) — «Отказ от `Boundary`»

- [x] Из норм app-яруса удалён раздел о `Boundary` и все требования завести зависимость, компилятор, `use Boundary`, `deps`/`exports`, `dirty_xrefs`, `classify_to` или отдельную тестовую границу; оглавление контекста остаётся модулем уровня контекста с `codec_plugins/0`, `authz_ns/0` и картой.
- [x] Правила публичности модулей и направлений между контекстами изложены как конвенция ролей и ревью; явно записано, что автоматической проверки публичности, направлений, циклов и ссылок точек входа на `ReadRepo`/`Repo`/`DAO` больше нет.
- [x] Явно записано, что `boundary_lint` не расширяется: правил `context-use`, `entry-use`, проверки циклов и `entry-read` нет; существующее `entry-query` остаётся как есть и на `ReadRepo` не переносится.
- [x] В `boundary_lint` изменено только `bc-index`: оглавление контекста без `use Boundary` принимается, контекст без оглавления по-прежнему нарушение; остальные правила не тронуты. Связанные комментарии/документация перестали утверждать, что направления между контекстами держит `boundary` при сборке.
- [x] Тесты `boundary_lint` обновлены: положительный случай оглавления без `use Boundary`, прежний отрицательный случай без оглавления; проверка `use Boundary` через алиас удалена или переписана; новых правил и тестов на них нет.
- [x] Нормы пайплайна и соглашений убирают компилятор `boundary` из шага `compile`, зависимость `boundary` и упоминания Boundary-предупреждений; `boundary-check` остаётся проверкой `boundary_lint`; `make rules-check` и тесты `boundary_lint` зелёные.

## Comments

Тикет 03 выполнен в ветке `ticket/03-drop-boundary`.

- `scripts/boundary_lint.exs`: `bc-index` принимает оглавление без `use Boundary`; контекст без
  оглавления по-прежнему нарушение, текст нарушения обновлён. Остальные правила не тронуты;
  комментарии о направлениях между контекстами больше не ссылаются на `Boundary` как на гейт.
- `test/scripts/boundary_lint_test.exs`: положительный случай оглавления без `use Boundary`,
  прежний отрицательный случай сохранён, `write_index` больше не пишет `use Boundary`, тест
  про `use Boundary` через алиас переписан под отсутствие требования.
- `docs/rules/app/10-architecture.md`: раздел «Boundary» заменён разделом «Публичность модулей и
  границы контекстов» — публичные/внутренние роли, направления, оглавление контекста без
  `use Boundary`, явная запись принятой потери автоматических проверок, запрет новых правил и
  неизменность `entry-query`; остальные app-файлы, library-свод и `Makefile` вычищены от
  Boundary-норм и `exports`/`deps`/`classify_to`.
- `CHANGELOG.md` не менялся (его ведёт тикет 05): готовый текст пункта — в разделе `## CHANGELOG`
  ниже.
- Проверки: `elixir scripts/boundary_lint.exs` — чисто; `MIX_TEST_PARTITION=2 mix test
  test/scripts/boundary_lint_test.exs` — 60 passed; `make rules-check` — 27 файлов, нарушений
  нет; `make layout-check` — нарушений нет; `make spec-check` — нарушений нет; `make compile` —
  успешно. Полный `make` не гонялся: он соберёт тикет 05.

## CHANGELOG

### Ломающие изменения контракта

- **`Boundary` удалён из обязательного стека приложения.** Почему: `use Boundary` с `deps` и
  `exports` требовался в каждом корне контекста, подсистемы, web, кодека, порта, фабрики, mix-таски
  и `test/support`, список `exports` доходил до десятков модулей, а динамические ссылки он всё равно
  не видел. Было → стало: удалить зависимость `{:boundary, ...}` из `mix.exs` и `mix.lock` и
  компилятор `[:boundary] ++ Mix.compilers()` из `compilers:`; убрать `use Boundary` с `deps:`,
  `exports:`, `check:`, `dirty_xrefs:` и `classify_to:` из `ProjectApp`, `Project.Domain.<BC>`,
  `Project.Codec`, `Project.Infra`, `Project.Authz`, `Project.ContextFactory`, `ProjectWeb`,
  `ProjectIngest`, mix-тасок и тестовой границы `ProjectTest` (модули `ProjectTest.*` остаются в
  `test/support/` как namespace обвязки). Модуль-оглавление `Project.Domain.<BC>` остаётся модулем
  уровня контекста: без `use Boundary`, по-прежнему объявляет `codec_plugins/0`, `authz_ns/0` и карту
  в `@moduledoc`. Публичные модули и направления между контекстами теперь держат правила ролей и
  ревью: другой контекст зовёт только публичные роли (usecases, View, ID и значения, ошибки,
  события и семейства, outbox, плагины кодека, `Supervision`, публичные воркеры и telemetry), а
  `Repo`, `.Pg`, `Schema`, `Specs`, `Projection`, `Process`, `Outbox.Repo` и прочие внутренние роли
  извне не используются. `boundary_lint` не расширяется: правил `context-use`, `entry-use`, проверки
  циклов и `entry-read` нет, `entry-query` остаётся как есть и на `ReadRepo` не переносится;
  автоматической проверки публичности, направлений, циклов и ссылок точек входа на
  `ReadRepo`/`Repo`/`DAO` больше нет — это принятая цена, как и невидимость динамических ссылок
  (`Module.concat`, `apply/3`, модуль из конфигурации) для статического анализа. Правило
  `boundary_lint` `bc-index` по-прежнему требует оглавление контекста, но больше не требует
  `use Boundary`.
