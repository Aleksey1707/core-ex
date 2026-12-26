# 04: Миграция фикстуры-потребителя и reference на новый свод

**What to build:** Фикстура-потребитель и reference-приложение перестают зависеть от `Boundary` и от ожидаемых Boundary-предупреждений. Фикстура показывает новый контракт чтения: экспортированный узкий `ReadRepo`, тонкий `Resolver` для `Core.Labels.Resolver` через `Config.repo!(ReadRepo)`, отсутствие `Query`. Все проверки сборки, вывода типов, `boundary_lint`, `spec_lint` и runtime-приёмки остаются зелёными.

**Blocked by:** 01 — Публичный ReadRepo, отказ от Query и Resolver подписей; 03 — Отказ от Boundary и правка bc-index

**Status:** resolved

**Spec:** [Публичный ReadRepo, Resolver без Query и отказ от Boundary](../spec.md) — «Implementation Decisions» и «Testing Decisions»

- [x] Фикстура-потребитель собирается без зависимости `boundary`, без компилятора `[:boundary]`, без `use Boundary`, `deps`/`exports`, `classify_to` и Boundary-сценариев; описание фикстуры больше не обещает проверку границ через `Boundary`.
- [x] Сценарии, существовавшие только для ожидаемых предупреждений `Boundary` (включая сценарий чужой границы и web-границы с `aliases: true`), удалены или переписаны без Boundary; ожидаемый храповик предупреждений не содержит Boundary-предупреждений и лишних предупреждений от удалённых сценариев.
- [x] Фикстура демонстрирует публичный узкий `ReadRepo` (в `exports`, с узким `View`) и тонкий `Resolver` с `@behaviour Core.Labels.Resolver`, вызывающий `ReadRepo` через `Config.repo!/1`; `Query` в примерах фикстуры нет; пример компилируется и участвует в проверках, где это предусмотрено.
- [x] Reference-приложение собирается, проходит свои тесты и runtime-приёмку без зависимости/компилятора `Boundary` и без `use Boundary` с `deps`/`exports`; его документация не ссылается на Boundary как на активную проверку.
- [x] `boundary_lint --consumer`, `spec_lint`, сверка предупреждений фикстуры, `make consumer-check` и `make reference-check` зелёные; новых правил `boundary_lint` и новых архитектурных тестов не добавлено.
- [x] В фикстуре и reference не осталось устаревших упоминаний `Query`/`Boundary` в примерах и документации.

## Comments

Мигрированы `fixtures/consumer` и `reference`: убраны зависимость и компилятор `boundary`, все `use Boundary` с `deps`/`exports`/`check`, тестовая граница `ProjectTest` и запись `boundary` из общего `mix.lock`; README, `config/config.exs` и комментарии обновлены под раздел свода «Публичность модулей и границы контекстов». Удалены Boundary-сценарии `scenarios/foreign.ex` (чужая граница) и `scenarios/web.ex` (web-граница с `aliases: true`); `scenarios/consumer_test.ex` оставлен без Boundary. В фикстуре `Account.Query` заменён на тонкий `Account.Resolver` (`@behaviour Core.Labels.Resolver`, `Config.repo!`) над публичным узким `Account.Names.ReadRepo`/`Account.Names.View` (read-модель без таблицы); ссылки `Account.ID`/`Values.UserID` и README обновлены. Reference уже использовал публичные `ReadRepo`/`View` без `Query`, поэтому в коде менялись только Boundary-объявления и ссылки в документации.

Проверки: `DOCKER=true make consumer-check` — `boundary-check`, `spec-check`, храповик 143 предупреждения без лишних; `DOCKER=true make reference-check` — сборка, `boundary_lint`, `spec_lint`, `credo -C reference`, 65 тестов и runtime-приёмка `check.exs`; `elixir scripts/boundary_lint.exs --consumer fixtures/consumer/lib` и `--consumer reference/lib` — чисто; `DOCKER=true make rules-check layout-check spec-check compile` — зелёные; `mix credo --strict -C consumer` — чисто; `fixtures/consumer/selftest.sh` — 4/4. Код библиотеки не менялся, поэтому библиотечные тесты не гонялись (финальный прогон — тикет 05). Заметки — `.scratch/public-read-repo-no-boundary/notes/04.md`.

## CHANGELOG

Отдельный пункт не требуется: миграция затрагивает только фикстуру-потребитель и reference-приложение репозитория (внутренние примеры и проверки), а публичные ломающие изменения уже описаны пунктами тикетов 01 (`Query` → публичный `ReadRepo`/`Resolver`) и 03 (отказ от `Boundary`); в `CHANGELOG.md` их вносит тикет 05.
