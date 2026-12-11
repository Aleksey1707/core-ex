# 03: Карты-константы

**What to build:** Норма «карты-константы» в `docs/rules/20-agreements.md`, проверка
`CredoChecks.ConstantMapPerLine` и починка шести существующих карт. Литеральная карта — непосредственное
значение атрибута модуля — с более чем одной парой: каждая пара на отдельной строке. Вне области:
`@type` / `@typep` / `@opaque` / `@spec` / `@callback`, структуры `%Mod{...}`, pattern-карты, карты
внутри списков, keyword-списков и `for`. Проверка подключается в default-конфиг `.credo.exs` и
consumer-конфиг; тесты — в `test/scripts/credo_checks_test.exs` (prior art — `ShortDo`,
`UseOptsPerLine`). Ратчета нет: `Order.Event.Codec`, два кодека `fixtures/consumer`, `@order`/`@parcel`
теста `TagsCase`, `@event` теста `LogFilter`.

Контекст: `.scratch/code-style-2/spec.md`, «Solution» п. 3, «Implementation Decisions / Карты-константы»,
«Testing Decisions» п. 2.

**Blocked by:** 02

**Status:** pending

- [ ] `docs/rules/20-agreements.md`, «Стиль кодирования»: подраздел «Карты-константы» с областью,
      исключениями и примером плохо / хорошо.
- [ ] `CredoChecks.ConstantMapPerLine` в `scripts/credo_checks.exs`: обход значений атрибутов
      модуля, отбрасывание перечисленных видов, предупреждение о литеральной карте с более чем
      одной парой на одной строке.
- [ ] Подключение в `.credo.exs`: default-конфиг и consumer-конфиг; `requires:` не меняется.
- [ ] Тесты в `test/scripts/credo_checks_test.exs`: положительный случай и отрицательные (одна пара,
      многострочная карта, `@type`, `%Mod{...}`, pattern-карта, карта в списке, карта в `for`),
      конфигурация `files:`.
- [ ] Шесть карт разбиты по парам на строки; `@standard`-список в `PromEx.Dashboards` не задет.
- [ ] Запись в `CHANGELOG.md` тем же коммитом.
- [ ] `make` и `make consumer-check` зелёные.

## Answer
