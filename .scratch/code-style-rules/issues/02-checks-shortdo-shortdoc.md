# 02: Чеки ShortDo и Shortdoc

**What to build:** Кастомные Credo-чеки для `do:`-формы и `@shortdoc`. `ShortDo` включён на `lib/` и `test/` с явным ratchet по файлам, где ещё есть нарушения. `Shortdoc` включён на Mix tasks; все задачи уже имеют `@shortdoc`. `make credo` зелёный.

**Blocked by:** 01

**Status:** resolved

- [x] `CredoChecks.ShortDo` существует, включён на `lib/` и `test/` с ratchet-списком файлов.
- [x] `CredoChecks.Shortdoc` существует и включён на `lib/mix/tasks/**`.
- [x] Сообщения чеков ссылаются на правило; ложных срабатываний на текущем чистом коде нет.
- [x] `mix credo --strict` и `make` зелёные; ratchet явный, без `# credo:disable`.
- [x] Чек ловит синтетическое нарушение (проверено вручную).

## Answer

`CredoChecks.ShortDo` (в `scripts/credo_checks.exs`) проверяет `if`/`unless`/`with` в обеих записях:
`do:`/`else:` на строке шапки, два блока на одной строке, многострочное тело (включая `else:` в
скобках), перенос тела под `do:` и блочную форму, которая помещается в `do: <тело>` при
`line_length: 120`. `CredoChecks.Shortdoc` требует `@shortdoc` у модулей `lib/mix/tasks/**`; сообщения
ссылаются на `docs/rules/20-agreements.md` и `mix help`.
Ratchet — `files: %{excluded: [...]}` у `ShortDo` в `.credo.exs`: 122 файла (94 `lib/`, 28 `test/`),
247 нарушений; список сокращается тикетами 03/04, `# credo:disable` нет.
Тесты: 14 сценариев `ShortDoTest` (все из `notes/02-shortdo-design.md` плюс `line_length`, захват,
два блока на строке, `unless`) и 3 `ShortdocTest` (есть/нет `@shortdoc`, не-Mix-task модуль).
Коммит `da7418e`.

Ревью: «помещается» доведено до физической строки ключа — с отступом длиннее `line_length` это
нарушение (тело одной строкой, но не влезает); `@blocks` сужен до `do`/`else`; сообщение и
проверка — ровно про `do:`-форму.
