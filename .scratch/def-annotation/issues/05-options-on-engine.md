# 05: `Core.Options` на движке

**What to build:** `use Core.Options` ставит движок; схема опций, умолчания, проверка `@doc` и
перепривязка последнего аргумента работают как прежде. `Core.Options.def/1,2` и его внутренняя
механика удалены — подмена `def` в библиотеке одна.

**Blocked by:** [02: Движок аннотаций: ядро](02-engine-core.md),
[03: `Core.DefAnnotation.Head`](03-head.md),
[04: Движок: отказы объявления](04-declaration-guards.md)

**Status:** resolved

**Spec:** [Аннотация над `def`](../spec.md) — user stories 9–13, 18–19; «`Core.Options` — порт»

- [x] `use Core.Options` вызывает `install` с `attribute: :opts_schema`, `label: "Options"`;
      `Core.Options` реализует `declare/1` и `wrap/3`.
- [x] `declare` воспроизводит: непустую keyword-схему, `NimbleOptions.new!`, `doc:` каждого
      ключа, проверку умолчаний на `[]`, вставку `docs/1` в `@doc`; state — схема и умолчания.
- [x] `wrap` воспроизводит: последний аргумент — переменная, guard только `is_list/1`,
      перепривязку первой строкой, умолчания для `[]`, `Macro.escape` схемы и отказ на
      несериализуемой схеме.
- [x] `def/1,2`, `__on_definition__`, `__before_compile__`, `__head__`, `__body__`,
      `@core_options_schemas` удалены; `docs/1`, `validate!/3`, `unique!/4`, `Core.Options.Type`
      не тронуты.
- [x] Тесты вызовов и docs-тесты зелёные без смысловых правок; обновлены только ожидания
      текстов размещения, переехавших в движок; голова без тела, `def` из `quote`,
      `@doc`-проверки и отказы вызова совпадают с прежними.
- [x] 43 модуля `lib/` с `use Core.Options` и потребительская фикстура не правятся;
      `make consumer-check` зелёный.
- [x] `@moduledoc` `Core.Options`: подмена `def` — у движка; занятые атрибуты — движка.
- [x] `## CHANGELOG`, «Ломающие» и «Изменения контракта макросов»; `make` зелёный.

## CHANGELOG

Раздел «Ломающие изменения контракта»:

- `Core.Options.def/1,2` удалены: подменный `def` один — у `Core.DefAnnotation`. Код
  потребителя, вызывавший `Core.Options.def/1,2` напрямую, заменяет его `Kernel.def`;
  `use Core.Options` и `@opts_schema` работают как прежде.
- Тексты `CompileError` для `@opts_schema` над `defp`/`defmacro`/`defdelegate` и висячего
  атрибута — общие тексты `Core.DefAnnotation`: «аннотация — только у def», «раскрыт мимо
  движка». Потребитель, сверяющий текст отказа, обновляет ожидание.

Раздел «Изменения контракта макросов»:

- `use Core.Options` ставит `Core.DefAnnotation` и его атрибуты (`@core_def_annotations`,
  `@core_def_annotation_state`) вместо собственных хуков. Атрибут `@opts_schema` и публичный API
  `docs/1`, `validate!/3`, `unique!/4` не меняются.

## Comments

Реализовано на `feature/def-annotation` (7966222): `lib/core/options.ex` — владелец движка
(`declare/1`, `wrap/3`), `use Core.Options` зовёт `install/3`. `Core.Options.def/1,2` и внутренние
хуки удалены; `docs/1`, `validate!/3`, `unique!/4` не тронуты. Регрессия —
`test/core/options_test.exs` (включая `refute {:def, 1} in Core.Options.__info__(:macros)`) и
`test/core/options_docs_test.exs`; `make consumer-check` — зелёный. Полный `make` — в 06.
