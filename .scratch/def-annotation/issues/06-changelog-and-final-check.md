# 06: Сводный CHANGELOG и финальная проверка

**What to build:** записи `## CHANGELOG` тикетов волны сведены в `CHANGELOG.md`; ADR, свод и
moduledoc сверены с реализованным API; фича проходит полный `make`, `mix docs` и
`make consumer-check` как выпускное состояние.

**Blocked by:** [01: ADR-0102 и норма «Аннотация над `def`»](01-adr-0102-and-rule.md),
[05: `Core.Options` на движке](05-options-on-engine.md)

**Status:** resolved

**Spec:** [Аннотация над `def`](../spec.md) — «Документация и контракт выпуска», «Testing
Decisions»

- [x] `CHANGELOG.md`, «Не выпущено»: «Новое» — `Core.DefAnnotation` с `Context` и `Head`;
      «Ломающие» — удаление `Core.Options.def/1,2` и общие тексты диагностики; «Изменения
      контракта макросов» — `use Core.Options` ставит движок. Тексты — из `## CHANGELOG`
      тикетов, пункты не дублируются.
- [x] ADR-0102, подраздел свода и moduledoc описывают реализованный контракт: пять полей
      `Context`, четыре функции `Head`, формат ошибок, порядок `use`; расхождений нет.
- [x] Все user stories спеки 1–21 закрыты тестами или нормой; непокрытое перечислено явно.
- [x] `make` зелёный целиком; `mix docs` собирается без предупреждений;
      `make consumer-check` зелёный.
- [x] В `.scratch` и `docs/` нет имён потребителей и абсолютных путей; `Status` тикета —
      `resolved`.

## Comments

Сведено на `feature/def-annotation` (7966222).

**CHANGELOG, «Не выпущено».** «Новое» — один пункт `Core.DefAnnotation`: `Context` из пяти полей
(`env`, `call`, `value`, `function`, `options`), `Head` с четырьмя функциями, `declare/1` один раз
на функцию, `wrap/3` на клаузу, порядок `use` (первый — внешний), авторская голова и домен.
«Ломающие изменения контракта» — удаление `Core.Options.def/1,2` и общие тексты `CompileError`
размещения с «было → стало». «Изменения контракта макросов» — `use Core.Options` ставит движок и
занимает `@core_def_annotations` / `@core_def_annotation_state`; `@opts_schema`, `docs/1`,
`validate!/3`, `unique!/4` не меняются. Дублей и отдельного пункта про `Head` нет.

**Сверка документации.** ADR-0102, `docs/rules/20-agreements.md` («Аннотация над `def`») и
`@moduledoc` `Core.DefAnnotation`, `Core.DefAnnotation.Context`, `Core.DefAnnotation.Head`,
`Core.Options` не расходятся с реализованным API: пять полей `Context`, четыре функции `Head`,
формат ошибок `<label>: <name>/<arity>: <reason>`, порядок `use` (первый — внешний), голова без
тела, динамические головы, неявный `try`, занятые атрибуты. Расхождения были три: запись
CHANGELOG приписывала всем функциям `Head` снятие умолчаний — `args/1` оставляет `\\` как написан;
ADR-0086 в двух местах называл подменный `def` как `Core.Options.def/2` — заменено на
`Core.DefAnnotation.def/2`; абзац свода «Проверяется» приписывал размещение атрибута
`Core.Options` — разделено: размещение (включая `defdelegate`) проверяет движок, `Core.Options`
оставляет ключ без `doc:`, значение, `@doc`, паттерн/guard. API не менялся.

**User stories 1–21.**

| Story | Чем закрыта |
|---|---|
| 1 | `Core.DefAnnotation.install/3`; владельцы `Probe`/`ProbeA`/`ProbeB`/`ProbeBuilder` в `test/core/def_annotation_test.exs`; `__using__` в `lib/core/options.ex` |
| 2 | тест «каждая клауза обёрнута, declare один раз, plain-функция не обёрнута» |
| 3 | он же и «state доходит до wrap на каждой клаузе» |
| 4 | он же, «ctx.value, ctx.function, ctx.env, ctx.options и @doc верны» |
| 5 | они же; у головы без тела `env.function == nil`, `ctx.function` — полная арность |
| 6 | раздел «отказы владельца»: строка, исключение, не-AST wrap, формат `<label>: fun/arity: reason` |
| 7 | раздел «install»: обязательные `attribute:`/`label:`, `attribute:`-атом, литеральный keyword `options:` через `Helper.Opts` |
| 8 | `test/core/def_annotation/head_test.exs` — все четыре функции |
| 9 | раздел «несколько владельцев» — независимые атрибуты одной функции |
| 10 | «первый use — внешний слой» |
| 11 | «домен головы остаётся авторским» (`test/core/options_test.exs`), паттерны и клаузы в `test/core/def_annotation_test.exs`; часть про вывод типов держит `make consumer-check` |
| 12 | «ctx.value, … и @doc верны», «голова без тела …» |
| 13 | «голова без тела с умолчаниями объявляет полную арность, клаузы находят state» |
| 14 | «динамическая голова с телом берёт функцию из env маркера» |
| 15 | «динамическая голова без тела с атрибутом — CompileError», «без атрибута — Kernel.def как есть» |
| 16 | «отказы объявления»: `defp`/`defmacro`/`defmacrop`, `defdelegate`, `Kernel.def`, `def` без `do:`, висячий атрибут |
| 17 | «def из quote модуля с движком в модуле без install — обычный Kernel.def» |
| 18 | `test/core/options_test.exs`, `test/core/options_docs_test.exs`; поведение вызовов и `docs/1` прежние |
| 19 | `refute {:def, 1} in Core.Options.__info__(:macros)` и `refute {:def, 2}`; норма — CHANGELOG и `@moduledoc` `Core.Options` |
| 20 | норма ADR-0102 и свода + публичный `Head`; сквозного сценария в потребительской фикстуре нет — он вне объёма спеки |
| 21 | «повторный use владельца», «атрибут, занятый другим владельцем» |

Непокрытое явно: story 20 закрыта нормой и тестами публичного `Head`, без end-to-end сценария
потребителя (Out of scope спеки); story 11 в части вывода типов закрыта храповиком
`make consumer-check`, а не отдельным тестом.

**Флакость `make test`.** Полный прогон выявил предсуществующую флакость `Core.Field.MetaTest`
(«inspect_hidden…»): порядок `Map.values/1` у map с atom-ключами зависит от порядка создания
атомов в VM, и ожидание `[:holder, :secret]` срабатывало не всегда. Проверка сделана
порядконезависимой (`Enum.sort/1`); поведение библиотеки не менялось, к движку аннотаций
падение не относится.

**Проверки.** `make` — все шаги зелёные, отдельно `make consumer-check`. `mix docs` предупреждений
про новые модули и ссылки не даёт; остальные предупреждения — существующие ссылки на hidden/private
модули и функции в старых `@moduledoc` и CHANGELOG, к волне не относятся. В `.scratch` и `docs/`
имён потребителей и абсолютных путей нет.

**Условия зелёного `make` вне контракта аннотаций.** Бамп `yaml_elixir` 2.13.0 (advisory в
транзитивной зависимости `mix_audit`) и порядконезависимая правка `Core.Field.MetaTest` —
предсуществующие дефекты полного прогона (advisory и флакость), а не часть контракта аннотаций;
без них шаги `audit` / `test` полного `make` не зелёные. В спеке названо 43 модуля `lib/` с
`use Core.Options`, фактически 38; ни один из них не правился.
