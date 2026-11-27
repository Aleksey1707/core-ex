# 06: D-layout: `layout_lint`, порядок, общий проход

**What to build:** `layout_lint` проверяет порядок `@doc`/`@doc false` → `@deprecated` → `@since` → `@impl` → `@spec` и условие пустой строки D. Все существующие блоки в `lib/` и `test/support/` приведены к D; `@impl` переставлен; `Core.Validator`/`Core.Mutator` получили `@typedoc`/`@doc` как образец. `make layout-check` зелёный.

**Blocked by:** 01, 03, 04, 05

**Status:** resolved

- [x] `layout_lint` проверяет порядок и D; сообщения ссылаются на правило; heredoc и границы `@spec` учтены.
- [x] Все существующие блоки в `lib/` и `test/support/` соответствуют D; `@impl` не ниже пустой строки и не прилипает при наличии spec; без spec/одной клаузы прилипание допустимо.
- [x] `Core.Validator`/`Core.Mutator` имеют `@typedoc` у публичных типов и `@doc` у `@callback`.
- [x] `make layout-check`, `mix test` и `make` зелёные; поведение не изменилось.
- [x] Нет `# credo:disable`/обходов; правило и чек совпадают.

## Answer

`layout_lint` (режим `:full`) проверяет блок `@doc`/`@doc false` → `@deprecated` → `@since` → `@impl` →
`@spec` и пустую строку после него: 1 — при многострочной `@spec` или >1 исходной клаузе, иначе 0;
границы heredoc и `@spec` берутся из AST (`end_of_expression`), голова `defmacro def(…)` не считается
клаузой. Механический проход: 111 блоков с `@impl` ниже `@spec`, 892 пустые строки убрано и 39
добавлено в 246 файлах (214 `lib/`, 32 `test/support/`); `Core.Validator`/`Core.Mutator` получили
`@typedoc` у четырёх публичных типов и `@doc` у колбэка. Добавлено 8 тестов (порядок, `@impl`/`@spec`,
D при одной/нескольких клаузах, многострочная spec, heredoc). CHANGELOG — пункт в «Ломающих
изменениях контракта». `MIX_TEST_PARTITION=1 make DOCKER=true` — зелёный (3641 passed, 10 excluded).
Коммит `036a764`.


Ревью: `layout_lint` ловит пустую строку внутри блока атрибутов; 17 таких мест в `quote`-кодогенерации
(`facade.ex`, `plugin.ex`, `es/event/codec.ex`, `web/event.ex`, `view/dumper.ex`) приведены к D,
пустая строка перед поясняющим комментарием к телу возвращена (19 мест).
