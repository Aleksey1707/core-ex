# 01: Аннотация над `defp`: opt-in `kinds:`

**What to build:** `install/3` принимает `kinds:` (литеральный непустой список без повторов из
`:def` и `:defp`, по умолчанию `[:def]`); `defp` получает полную семантику `def`; в модуле с
любым владельцем движок подменяет и `def`, и `defp`, а вид вне набора владельца — прозрачный
pass-through, аннотация над ним — `CompileError`. `Core.Options` остаётся `[:def]`.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Аннотация над `defp`: opt-in `kinds:`](../spec.md) — user stories 1–22;
«Публичный контракт», «Подмена и гейт по виду», «Внутреннее устройство», «Документы»,
«Testing Decisions»

- [x] `install/3`: `kinds:` с валидацией (`Core.Helper.Opts`), канонический порядок
      `[:def, :defp]`, отказ `DefAnnotation: kinds`; запись владельца — 5-кортеж с `kinds`.
- [x] `install` всегда импортирует подменные `def/1,2` и `defp/1,2`, исключая оба из `Kernel`;
      `Core.DefAnnotation.defp/1,2` документирован, fallback — `Kernel.defp`.
- [x] Предикат движка по виду; `__head__` / `__body__` получают вид внутренним аргументом; гейт
      по `kinds:` раньше размещения и динамической головы.
- [x] `@on_definition`: `:def` — прежний текст «раскрыт мимо движка»; прочие виды — «аннотация —
      только у <kinds>»; `defp` без `do:` — «раскрыт мимо движка»; `Kernel.defp` — kinds-текст.
- [x] Семантика `defp`: клаузы, guards, умолчания, голова без тела, динамическая голова с телом,
      неявный `try`, размещение, висячий атрибут, значение `nil`, state на клаузах.
- [x] Pass-through обоих видов; `defp` из `quote` в модуле без `install` — `Kernel.defp`;
      несколько владельцев с разными `kinds:` — импорт не вытесняется.
- [x] Тесты в `Core.DefAnnotationTest` (приёмы `compile` / `assert_compile_error`, обёртка-вызов
      приватной функции); `Core.OptionsTest` — регрессия без правок.
- [x] ADR-0103 + указатель в ADR-0102; раздел свода «Аннотация над определением» с нормами
      `kinds:`, always-substitute, `@doc` для `defp`; термины в `CONTEXT.md`; дополнены
      невыпущенные пункты `CHANGELOG.md`.
- [x] `mix format`, целевые тесты, полный `make`, `mix docs`.

## CHANGELOG

Дополнены невыпущенные пункты (движок сам ещё в «Не выпущено», новых не заводится):

- «Новое» — `Core.DefAnnotation` над `def` и `defp`, `kinds:`, семантика `defp`, неизменность
  `Core.Options`.
- «Изменения контракта макросов» — движок подменяет `defp` в модулях `use Core.Options`
  прозрачно, тексты отказов прежние.

## Comments

Реализовано на `master`: `lib/core/def_annotation.ex` (install/`kinds:`, подменный `defp`,
гейт по виду в `__head__`/`__body__`, kinds-тексты в `@on_definition`), тесты —
`test/core/def_annotation_test.exs` (разделы «defp», «kinds:», отказы размещения `defp`).
`Core.OptionsTest` не менялся. Документы: ADR-0103, указатель в ADR-0102, раздел свода
«Аннотация над определением», термины `CONTEXT.md`, дополнения `CHANGELOG.md`. Полный `make`:
3739 тестов, 10 excluded — зелёный.
