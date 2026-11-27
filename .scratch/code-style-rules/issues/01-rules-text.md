# 01: Текст правил

**What to build:** Свод описывает пять норм оформления: `do:`-форму, identity-клаузы и поведение Elixir 1.21, передачу `%Context{}`, порядок `@doc`/`@deprecated`/`@since`/`@impl`/`@spec` с условием пустой строки, а также правило примеров (`iex>` — только с `doctest`, остальные — `text`). У каждой нормы есть пример «плохо / хорошо» или строка `Проверяется:`. Код не меняется.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] `do:`-форма: тело одной строкой, `do:` отдельной строкой, область `if`/`unless`/`with`, мультиблоки целиком, многострочная шапка `with`, предикат «одна строка после `mix format`».
- [x] Identity: рукописный код — связка; генерируемый — читаемость вперёд, 1.21 сохраняет форму, на 1.20 потеря точности принята; `case` из identity удаляется.
- [x] Context: «субъект первым, ambient последним»; `Core.Context`/`Context.Accessor`/`Repo.Sc` — исключение; `context, fun, opts` — компромисс; `Core.Bind` с `_`.
- [x] doc/spec/impl: порядок, D, `@impl` в блоке описания, `@doc`/`@moduledoc` политика, `@typedoc`/`@callback`, покрытие спек, содержание, `@shortdoc`/`@deprecated`/`@since`.
- [x] doctest: `iex>` — только с `doctest`; остальные примеры — `text`.
- [x] `make rules-check` и `make` зелёные; код не изменён.

## Answer

Добавлены H2 `do:`-форма и Identity-клаузы, переписаны Context («субъект первым, окружение
последним») и Документация/Спецификации типов: порядок блока и условие пустой строки, `@impl`,
политика `@doc`/`@moduledoc`, `@typedoc`/`@callback`, покрытие спек, примеры с `doctest`.
`Проверяется:` — `mix credo --strict` (`CredoChecks.ShortDo`), `make consumer-check`,
`make layout-check`, `mix credo --strict` (`CredoChecks.Shortdoc`).
Правка — только `docs/rules/20-agreements.md`, коммит `e9d0f84`.
