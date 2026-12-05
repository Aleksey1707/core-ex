# 06: Сводный CHANGELOG и финальная проверка

**What to build:** записи `## CHANGELOG` тикетов волны сведены в `CHANGELOG.md`; ADR, свод и
moduledoc сверены с реализованным API; фича проходит полный `make`, `mix docs` и
`make consumer-check` как выпускное состояние.

**Blocked by:** [01: ADR-0102 и норма «Аннотация над `def`»](01-adr-0102-and-rule.md),
[05: `Core.Options` на движке](05-options-on-engine.md)

**Status:** ready-for-agent

**Spec:** [Аннотация над `def`](../spec.md) — «Документация и контракт выпуска», «Testing
Decisions»

- [ ] `CHANGELOG.md`, «Не выпущено»: «Новое» — `Core.DefAnnotation` с `Context` и `Head`;
      «Ломающие» — удаление `Core.Options.def/1,2` и общие тексты диагностики; «Изменения
      контракта макросов» — `use Core.Options` ставит движок. Тексты — из `## CHANGELOG`
      тикетов, пункты не дублируются.
- [ ] ADR-0102, подраздел свода и moduledoc описывают реализованный контракт: пять полей
      `Context`, четыре функции `Head`, формат ошибок, порядок `use`; расхождений нет.
- [ ] Все user stories спеки 1–21 закрыты тестами или нормой; непокрытое перечислено явно.
- [ ] `make` зелёный целиком; `mix docs` собирается без предупреждений;
      `make consumer-check` зелёный.
- [ ] В `.scratch` и `docs/` нет имён потребителей и абсолютных путей; `Status` тикета —
      `resolved`.
