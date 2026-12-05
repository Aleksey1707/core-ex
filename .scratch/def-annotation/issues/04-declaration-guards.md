# 04: Движок: отказы объявления

**What to build:** неверное объявление аннотации отклоняется при сборке с общим текстом движка:
атрибут над `defp`/`defmacro`/`defmacrop`, над `defdelegate`/`Kernel.def`, перед второй клаузой,
между головой без тела и клаузой, висячий атрибут, динамическая голова без тела, повторный `use`
владельца, занятое имя атрибута.

**Blocked by:** [02: Движок аннотаций: ядро](02-engine-core.md)

**Status:** resolved

**Spec:** [Аннотация над `def`](../spec.md) — user stories 15–16, 21; «Механика движка»,
«Testing Decisions»

- [x] `@on_definition` движка: атрибут над `defp`/`defmacro`/`defmacrop` — `CompileError`
      «аннотация — только у `def`»; над `defdelegate`/`Kernel.def`/`def` без `do:` — «раскрыт
      мимо движка»; имя атрибута и `kind` в тексте.
- [x] `@before_compile` движка: висячий атрибут — `CompileError` «висячий атрибут: за ним нет
      def».
- [x] Атрибут перед второй клаузой и между головой без тела и первой клаузой — `CompileError`
      с текстом размещения.
- [x] Динамическая голова без тела: с атрибутом — `CompileError`; без атрибута — `Kernel.def`
      как есть.
- [x] Повторный `use` того же владельца и атрибут, занятый другим владельцем, — `CompileError`
      при сборке.
- [x] Тесты через `Code.compile_string` с приёмом `assert_compile_error`; тексты не упоминают
      «схему опций»; `make` зелёный.

## Comments

Реализовано на `feature/def-annotation` (7966222): `__on_definition__` / `__before_compile__` и
`__head__` в `lib/core/def_annotation.ex`; отказы закреплены в `test/core/def_annotation_test.exs`
(разделы «отказы объявления», «отказы владельца»). Общие тексты диагностики — в CHANGELOG,
«Ломающие изменения контракта». Полный `make` — в 06.
