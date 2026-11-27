# 04: `do:`-форма в `test/` и полное включение `ShortDo`

**What to build:** `test/` и `test/support/` приведены к `do:`-форме; ratchet `ShortDo` пуст; чек работает без исключений. Поведение тестов не меняется.

**Blocked by:** 03

**Status:** resolved

- [x] `ShortDo` не находит нарушений в `test/`; ratchet пуст.
- [x] `mix credo --strict`, `mix test` и `make` зелёные.
- [x] Нет исключений и `# credo:disable`.

## Answer

В `.credo.exs` у `ShortDo` снят `files.excluded` (ratchet пуст), остался `included: ["lib/", "test/"]`;
комментарий про ratchet убран. В `test/` и `test/support/` исправлено 33 нарушения в 28 файлах:
23 `if`/`with` разнесены на `do:`-строки, 8 присваиваний `x = if` разбиты, 2 блока свёрнуты.
Структурные правки — только там, где `if` стоит аргументом/значением контейнера: 3 места переведены
в скобочную форму `if(...)`, один `fn` раскрыт в блок, форматтер добавил одну пустую строку.
Проверки: `mix credo --strict` (без исключений), `format`/`compile --warnings-as-errors`/`layout_lint`/
`spec_lint` — зелёные; `MIX_TEST_PARTITION=2 mix test` — 3633 passed, 10 excluded.
Коммит: `181ff04` (`style: normalize do: form in test`).
