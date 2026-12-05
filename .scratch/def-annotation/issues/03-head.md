# 03: `Core.DefAnnotation.Head`

**What to build:** владелец аннотации разбирает голову функции публичными функциями: аргументы,
guards, последний аргумент и связываемые паттерном переменные. Модуль не знает про движок и
`Core.Options`.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Аннотация над `def`](../spec.md) — user stories 8, 20; «Публичный контракт», `Head`

- [x] `args/1` — аргументы без `when`, `\\` сохраняется; голова-атом (`def f`) — `[]`.
- [x] `guards/1` — конъюнкты `when`, `and` развёрнут; без `when` — `[]`.
- [x] `last_arg/1` — последний аргумент, `\\` снят; без аргументов — `nil`.
- [x] `vars/1` — переменные, связываемые паттерном; `_` и запиненные `^var` не входят; `\\`
      снимается; деструктуризация даёт все переменные; литерал/struct без переменных — `[]`.
- [x] `@spec`, `@moduledoc` с семантикой и юнит-тесты на формах головы; `## CHANGELOG` дополняет
      пункт «Новое» движка; `make` зелёный.

## CHANGELOG

Раздел «Новое» (дополнение к пункту `Core.DefAnnotation`): `Core.DefAnnotation.Head` — разбор
головы функции (`args/1`, `guards/1`, `last_arg/1`, `vars/1`) для владельцев аннотаций.

## Comments

Реализовано на `feature/def-annotation` (7966222): `lib/core/def_annotation/head.ex`, тесты
`test/core/def_annotation/head_test.exs`. Пункт CHANGELOG влит в запись `Core.DefAnnotation` (02).
Полный `make` — в 06.
