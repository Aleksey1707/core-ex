# 01: Плейсхолдеры Project и ProjectApp

**What to build:** Потребительский свод, примеры и линтер используют `Project`, `:project`, `ProjectApp`, `ProjectWeb`, `ProjectIngest`, `ProjectTest`. `ProjectApp` остаётся независимым композиционным корнем, bounded contexts — независимыми top-level Boundary. Реальные приложения не переименовываются.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Активные потребительские документы и примеры не используют плейсхолдеры `MyApp` / `MyAppApp`.
- [x] `ProjectApp` — независимая граница корня; `Project` не является Boundary и не требует `top_level?: true` на контекстах.
- [x] `ProjectApp` распознаётся `entry-query` по существующему суффиксу `App`; обновлён словарь допустимых корней и его тесты.
- [x] CHANGELOG содержит соответствие старых и новых плейсхолдеров и явно не требует переименования модулей потребителя.
- [x] `make` зелёный.

## Answer

Плейсхолдеры свода, README, CONTEXT и moduledoc `lib/**` переименованы: `MyApp` → `Project`,
`:my_app` → `:project`, `MyAppApp` → `ProjectApp`, `MyAppWeb` → `ProjectWeb`, `MyAppIngest` →
`ProjectIngest`, `MyAppTest` → `ProjectTest`; пути и имена файлов — snake_case. Исторические ADR,
`docs/adr/**`, старая `.scratch/**` и `fixtures/consumer/**` не тронуты.

Словарь допустимых корней `scripts/rules_lint.exs` (`@app_roots`) принимает `Project`, `ProjectApp`,
`ProjectIngest`, `ProjectTest`, `ProjectWeb`; добавлен тест словаря в `test/scripts/rules_lint_test.exs`.
В `test/scripts/boundary_lint_test.exs` добавлен тест: `ProjectApp` распознаётся `entry-query` по
суффиксу `App`, а `Project` сам точкой входа не становится.

`docs/rules/app/10-architecture.md` фиксирует: `Project` границей не является, `ProjectApp` —
независимая граница корня, `Project.Codec`, `Project.Infra`, `Project.Authz` и
`Project.Domain.<BC>` — отдельные top-level Boundary; `top_level?: true` на контекстах не вводится.
CHANGELOG в «Не выпущено» содержит таблицу соответствия и строку, что переименование модулей
реального потребителя не требуется.

`make DOCKER=true`: зелёный (3817 тестов, 10 excluded; dialyzer, credo, audit — без замечаний).
