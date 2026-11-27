# 03: `do:`-форма в `lib/`

**What to build:** Все `if`/`unless`/`with` в `lib/` приведены к `do:`-форме: тело одной строкой, `do:` отдельной строкой, блок — когда не помещается или есть несколько блоков. Блоки, которые должны стать короткими, свёрнуты. Ratchet `ShortDo` по `lib/` пуст. Поведение не меняется.

**Blocked by:** 01, 02

**Status:** resolved

- [x] `ShortDo` не находит нарушений в `lib/`; ratchet не содержит файлов `lib/`.
- [x] `mix test` и `make` зелёные; поведение не изменилось.
- [x] Нет `# credo:disable`, heredoc-обходов и изменения текстов логов.
- [x] Механическая правка отделена от смысловых изменений; diff читается.

## Answer

94 файла, 214 нарушений (117 ключевых, 97 блочных): 95 блоков свёрнуто, 8 многострочных `do:`/`else:`
переведены в блок, ratchet `.credo.exs` без `lib/`. Структурные правки: `def …, do: if(...)` → блок
(`bind.ex`, `labels/fields.ex` ×2, `es/event/codec.ex`, `es/personal/test.ex`, `struct.ex`);
`if(...)` в аргументе/значении — многострочный вызов (`field/spec.ex`, `field.ex`, `es/event/codec.ex`,
`es/aggregate/load/plan.ex`, `prom_ex/dashboards.ex`, `prim/opts.ex`); локальные `value`/`quoted`
(`struct.ex`, `fields/kind.ex`), `@type(code :: …)` в `enum.ex`. Проверки: `credo --strict`,
`format --check-formatted`, `layout/spec/rules_lint`, `mix test` (3633 passed, 10 excluded) — зелёные;
AST совпадает, кроме `kind.ex` и `struct.ex` (добавленные переменные). Коммит `03959f0`.
