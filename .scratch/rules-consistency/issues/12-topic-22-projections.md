# 12: Тема 22 — проекции

**What to build:** Нормы объявления проекции, `project/1`, `clear/0`, чекпоинта, дерева, `await`,
пересборки, удаления и алертов сверены с кодом, ADR-0009, ADR-0011, ADR-0013, ADR-0030, ADR-0080 и
соседними темами; протухшие факты устранены. Файл есть только в основном ярусе; app-темы 15, 16,
18 и 17 проверяются на ссылки.

**Blocked by:** 01

**Status:** resolved

- [x] Опции `use Core.Es.Projection`, обязательные `project/1` и `clear/0` совпадают с кодом и
  проверками сборки.
- [x] Механика чекпоинта, `await` и пересборки не противоречит темам 13, 14, 19.
- [x] Имена метрик и алертов проекций сверены с темой 21 и кодом.
- [x] Нормы ПДн read-модели согласованы с темой 23.
- [x] Находки — в `## Findings` этого тикета, спорное — в `## Decisions`; app-ярус не правился,
  `CHANGELOG.md` не требуется.
- [x] `make rules-check` зелёный (26 файлов, нарушений нет).

## Findings

Строки — на момент находки, до правки.

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 12-01 | `docs/rules/22-projections.md:352-355` | протухший факт: «первая пачка новой версии очищает read-модель через `clear/0` и прогоняет историю заново»; `Core.Es.Projection.Batch` в этой пачке (`start/3`) только очищает таблицы и ставит чекпоинт в начало с целью, события прогоняют следующие пачки | средняя | починено |
| 12-02 | `docs/rules/22-projections.md:366` | коллизия норм и правило ↔ ADR: миграция при пересборке «SHOULD быть расширяющей», хотя ADR-0011 говорит «только расширяющая», а следующий тезис той же нормы отправляет несовместимую миграцию в новую проекцию; `app/18`, «Expand / contract» тоже запрещает несовместимые правки | средняя | починено |
| 12-03 | `docs/rules/22-projections.md:455` | протухший факт, неверный указатель: «перечень — его moduledoc»; moduledoc `Core.Es.PromEx` перечисляет группы событий и polling-gauges, но не точные имена вроде `projection_retry_total`; точный перечень и подключение — README | низкая | починено |
| 12-04 | `docs/rules/22-projections.md:18,92` ↔ `docs/rules/app/13-repos.md:82-84,562-563` | дубль нормы между ярусами: `name:` SHOULD называть read-модель и `ReadRepo MAY` читать таблицы чужой read-модели своего контекста повторены в обоих ярусах | низкая | в журнал решений |
| 12-05 | `docs/rules/22-projections.md:39-47` | сверка: перечисленные в 22 отказы `CompileError` и предупреждения совпадают с `lib/core/es/projection.ex`, `lib/core/es/check.ex` и сценариями `fixtures/consumer/scenarios/projection.ex`; цель `make consumer-check` существует | — | не дефект |
| 12-06 | `docs/rules/22-projections.md:210-265` | сверка: `await/3`, `await/4`, сужение ID и версии, `:inline`, `wait_option/0` совпадают с `lib/core/es/projection.ex`, `lib/core/es/projection/await.ex` и `fixtures/consumer/scenarios/await.ex` | — | не дефект |
| 12-07 | `docs/rules/22-projections.md:459-473` | сверка: имена `my_app_prom_ex_es_projection_*` и условия алертов совпадают с `lib/core/es/prom_ex.ex` и таблицей темы 21; `EsProjectionRetrying` правой ветки не несёт по 21 | — | не дефект |
| 12-08 | `docs/rules/22-projections.md:117-147` | сверка: ПДн read-модели — `KeyDestroyed`, субъект в таблице, `%Destroyed{}` и проверки `Core.Es.ProjectionCase` — совпадают с темой 23 и `lib/core/es/projection_case.ex` | — | не дефект |
| 12-09 | `docs/rules/22-projections.md:173-198` | сверка: `notifications:`, `enabled: false`, пустой `projections:`, `watch_list/1` и отказ второго дерева совпадают с `lib/core/es/projection/supervisor.ex` и `listener.ex` | — | не дефект |
| 12-10 | `docs/rules/22-projections.md:428-450` | сверка: удаление — `Core.Es.Migration.delete_checkpoint/1`, имя не переиспользуется; пример миграции совпадает с moduledoc и app/18 | — | не дефект |

- 12-01 — стало: «первая пачка новой версии очищает read-модель через `clear/0` и возвращает
  чекпоинт в начало, следующие пачки прогоняют историю заново».
- 12-02 — стало: «Миграция таблиц read-модели при пересборке на месте MUST быть расширяющей».
- 12-03 — стало: «перечень и подключение — README».

## Decisions

### 12-04: `name:` и `ReadRepo MAY` повторены в 22 и app/13

- **Находка:** `docs/rules/22-projections.md:18,92` и `docs/rules/app/13-repos.md:82-84,562-563`
  несут одни и те же нормы: `name:` SHOULD называть read-модель и ReadRepo MAY читать таблицы
  чужой read-модели своего контекста. `00-index.md`, «Как добавлять правило», требует, чтобы
  правило жило в одном файле, а копии расходились при правке одной из них.
- **Варианты:** (a) оставить как есть: 22 описывает контракт библиотеки, app/13 — раскладку
  приложения; (b) оставить `name:` в 22 (он привязан к чекпоинту, метрикам и логам), а в app/13
  заменить его ссылкой; `ReadRepo MAY` оставить в app/13, а в 22 заменить ссылкой; (c) убрать обе
  нормы из 22, оставив ссылки на app/13.
- **Рекомендация:** (b): у каждой копии свой контекст, но владелец один — механика имени в 22,
  раскладка чтения в app/13; текст копии-проигравшего заменяется ссылкой.
- **Цена:** правка `docs/rules/app/13-repos.md` и её пункт в `CHANGELOG.md`; из 22 уходит
  развёрнутое описание чтения чужой таблицы, остаётся ссылка.
- **Решение пользователя:** —

## Answer

Тема 22 сверена с кодом `Core.Es.Projection`, `Core.Es.Projection.*`, `Core.Es.Migration` и
`Core.Es.PromEx`, ADR-0009, ADR-0011, ADR-0013, ADR-0030, ADR-0080, темами 13, 14, 19, 21, 23 и
app/15, app/16, app/17, app/18.

- **Объявление и проверки.** `name:`, `events:` (модули и семейства), `version:`, `personal:`,
  `repo:`, `codec:` и обязательные `project/1` / `clear/0` совпадают с `use` и `@before_compile`;
  перечисленные `CompileError`, предупреждения на строке `use` и проверки `ProjectionCase`
  совпадают с кодом и сценариями фикстуры-потребителя. Исправлены формулировки пересборки и
  миграции (12-01, 12-02).
- **Чекпоинт, `await`, пересборка.** Механика `Batch`/`Checkpoint`/`Await`, `:outdated`,
  `:projection_rebuilding`, `:projection_timeout`, `:inline` и `wait_option/0` не противоречат
  темам 13, 14, 19 и ADR-0011, ADR-0013, ADR-0030, ADR-0080.
- **Метрики и алерты.** Имена `my_app_prom_ex_es_projection_*`, `repo` и условия
  `EsProjectionLagging` / `EsProjectionRebuildLong` / `EsProjectionOutdated` /
  `EsProjectionSignalLost` / `EsProjectionRetrying` совпадают с `Core.Es.PromEx` и темой 21;
  ссылка на перечень исправлена (12-03).
- **ПДн read-модели.** `KeyDestroyed`, идентификатор субъекта рядом с ПДн, `%Destroyed{}` и
  проверки `Core.Es.ProjectionCase` согласованы с темой 23; новых расхождений нет.
- **Дерево и удаление.** `notifications:`, `enabled: false`, пустой `projections:`, `watch_list/1`,
  отказ второго дерева и `Core.Es.Migration.delete_checkpoint/1` совпадают с кодом; ссылки на
  app/17 и app/18 живы.
- **Дубли.** Две нормы между 22 и app/13 — `name:` и `ReadRepo MAY` — вынесены в `## Decisions`
  (12-04), чужие файлы не правились.

Проверки: `make rules-check` — 26 файлов, нарушений нет. Код библиотеки, app-ярус и `CHANGELOG.md`
не менялись.
