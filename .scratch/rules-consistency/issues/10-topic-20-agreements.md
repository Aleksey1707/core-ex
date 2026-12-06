# 10: Тема 20 — соглашения

**What to build:** Нормы CQS, логирования, `@spec` / `@doc`, guards, алиасов, safe против bang,
разделителей модуля и длины строки сверены с кодом, Credo-конфигом, ADR-0012 и соседними темами;
протухшие имена чеков и противоречия устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Каждый названный Credo-чек и шаг `make` существует и проверяет заявленное (10-02, 10-03,
  10-07, 10-08, 10-10 … 10-16).
- [x] Нормы `@spec` / `@doc` и сгенерированных функций сверены с `DEBT.md` и темой 13
  (10-06, 10-17).
- [x] Правила логирования не противоречат теме 21 (метрики, трейсы, ПДн в выводе) (10-11, 10-18).
- [x] Примеры и CQS согласованы с темами 11 и 13 (10-01, 10-04, 10-05, 10-12).
- [x] Находки — в `## Findings`; спорного нет; правка app-яруса — в `## CHANGELOG`.
- [x] `make rules-check` зелёный (26 файлов, нарушений нет).

## Findings

Строки — на момент находки, до правки.

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 10-01 | `docs/rules/20-agreements.md:271` | протухший факт: пример `Error.domain(__MODULE__, :no_value, prim, message: …)` не компилируется — конструктор принимает keyword-attrs (`domain/1,2`), а не позиционный `code`. Заменён на `Error.domain(code: :no_value, ns: :prim, message: …, detail: prim)` | средняя | починено |
| 10-02 | `docs/rules/20-agreements.md:114` | «Проверяется» неполно: `Credo.Check.Refactor.IoPuts` исключает ещё `lib/core/release.ex`, `lib/core/outbox/release.ex`, `lib/core/mq/dlq/release.ex`; список дополнен | низкая | починено |
| 10-03 | `docs/rules/20-agreements.md:832` | коллизия нормы и чека: правило требовало каждую опцию `use` на отдельной строке, а `CredoChecks.UseOptsPerLine` разрешает единственную опцию в строке `use` (`use ExUnit.Case, async: true`); норма приведена к проверке | средняя | починено |
| 10-04 | `docs/rules/20-agreements.md:148-150` | коллизия с `app/10-architecture.md`, «Usecases»: «команда usecase → версия» и `{:accepted, …}` без `{:ok, …}`; у state-stored команда — `Result.unit()`, у event-sourced успех — `{:ok, {:accepted, id, version}}`. Формы возвратов приведены к app/10 | средняя | починено |
| 10-05 | `docs/rules/20-agreements.md:152-153` | та же коллизия: исключение CQS описано как `{:projected, view}`, а app/10 даёт `{:ok, {:projected, view}}` | средняя | починено |
| 10-06 | `docs/rules/20-agreements.md:513` | битая ссылка: в `11-domain.md` заголовок «Плагин по полям», без `(fields:)`; ссылка исправлена | низкая | починено |
| 10-07 | `docs/rules/20-agreements.md:54` | протухший факт: `Credo.Check.Warning.UnsafeToAtom` включён не «для `lib/`», а вне `test/` (включая `scripts/`); формулировка исправлена | низкая | починено |
| 10-08 | `docs/rules/20-agreements.md:58` | протухший факт: `CredoChecks.FunctionExported` покрывает и `scripts/`, не только `lib/` и `test/`; область исправлена | низкая | починено |
| 10-09 | `docs/rules/app/20-agreements.md:150` | протухший факт: Credo не сравнивает пути без `*` префиксом и `Path.wildcard` раскрывает фигурные скобки; ложное пояснение убрано, список путей задач релиза не изменился | низкая | починено |
| 10-10 | `docs/rules/20-agreements.md:19-20` | сверка: `Readability.MaxLineLength` настроен на 120 (`.credo.exs:105`), `make` держит пайплайн; `mix format` литералы не переносит | — | не дефект |
| 10-11 | `docs/rules/20-agreements.md:92-93` | сверка: `test/core/es/transact_test.exs` и `test/core/es/aggregate/process_test.exs`, describe «повтор после отказа записи» существуют; `debug` на повтор и `warning` на исчерпание совпадают с кодом | — | не дефект |
| 10-12 | `docs/rules/20-agreements.md:130-142` | сверка: список допустимого в `Transact.run` совпадает с app/10, «Что можно внутри `Transact.run`»; `ArgumentError` в `Projection.Await.run/6` и `Agg.Process.execute` покрыт тестами | — | не дефект |
| 10-13 | `docs/rules/20-agreements.md:343-344`, `611` | сверка: `make consumer-check` собирает `fixtures/consumer`, сверяет предупреждения с маркерами `# expect:` и тем самым проверяет форму результата генерируемого кода | — | не дефект |
| 10-14 | `docs/rules/20-agreements.md:391`, `712-715` | сверка: `scripts/layout_lint.exs` проверяет порядок блока `@doc → @deprecated → @since → @impl → @spec`, пустую строку после `@spec`, форму и наличие маркеров, переходы, блоки и размещение приватного по вызывающим | — | не дефект |
| 10-15 | `docs/rules/20-agreements.md:547` | сверка: `scripts/spec_lint.exs` проверяет `@spec` / `@callback` / `@type` через `Core.Result`; `make spec-check` — 381 файл, нарушений нет | — | не дефект |
| 10-16 | `docs/rules/20-agreements.md:918-920`, `1012-1018` | сверка: `CredoChecks.UseOpts` и `CredoChecks.OptsSchema` включены в `.credo.exs` с областями `lib/`; описанные срабатывания совпадают с реализацией `scripts/credo_checks.exs` | — | не дефект |
| 10-17 | `docs/rules/DEBT.md:26-35`, `112-125`, `232-252` | сверка: записи о длинном `quote`, генерируемых функциях вне границы типов, `@typedoc` / `@doc` и примерах без `doctest` актуальны; норма 20 не обещает больше `DEBT.md` | — | не дефект |
| 10-18 | `docs/rules/20-agreements.md:78-114`; `docs/rules/21-observability.md:215-219`, `275-282` | сверка: уровни и формат логов не противоречат 21; `trace_id` / `span_id` приходят из metadata и не интерполируются в текст, ПДн в лог не выводятся | — | не дефект |
| 10-19 | `docs/rules/20-agreements.md`, `docs/rules/app/20-agreements.md` | сверка: вендор-специфичных имён, путей и файлов инструкций нет | — | не дефект |
| 10-20 | `docs/rules/app/20-agreements.md:143-150` | сверка: `Readability.Specs`, `EnumValuesTable`, `UnsafeToAtom`, `PassAsyncInTestCases`, `IoPuts` существуют; области совпадают с `.credo.exs` (исключение контроллеров — конфиг потребителя, в репозитории не проверяется) | — | не дефект |
| 10-21 | `docs/rules/app/20-agreements.md:25-45` | сверка: пайплайн потребителя зовёт `deps/core/scripts/*.exs` для `boundary-check` / `rules-check` / `layout-check` / `spec-check`; `security` — шаг приложения, в библиотеке цели нет и быть не должно | — | не дефект |

## CHANGELOG

Правка app-яруса (`docs/rules/app/20-agreements.md`) — пункт в «Не выпущено», раздел «Новое»:

```markdown
- **Уточнение в `app/20-agreements.md`.** Из описания исключений `Refactor.IoPuts` убрано
  неверное пояснение о том, как Credo сопоставляет пути; список путей задач релиза не изменился.
  Правка кода потребителя не требуется.
```

## Answer

Тема 20 сверена в обоих ярусах с кодом, `.credo.exs`, `scripts/credo_checks.exs`,
`scripts/layout_lint.exs`, `scripts/spec_lint.exs`, ADR-0012, ADR-0014, `DEBT.md` и темами 11,
13, 19, 21.

- **Credo-чеки и `make`.** `Readability.MaxLineLength` (120), `StrictModuleLayout`, `AliasOrder`,
  `UnsafeToAtom` и все `CredoChecks.*` из текста существуют; `layout-check`, `spec-check`,
  `credo`, `consumer-check`, `rules-check` — реальные цели. Уточнены области `UnsafeToAtom`,
  `FunctionExported` и исключения `IoPuts`; норма `UseOptsPerLine` приведена к фактическому
  разрешению единственной опции в строке `use`.
- **`@spec` / `@doc` и `DEBT`.** Нормы покрытия спек, порядка блока, `@impl`, `@typedoc`,
  `@doc` у `@callback`, примеров и генерируемых функций совпадают с реализацией
  `layout_lint` / `spec_lint` / `Core.Options`, ADR-0014 и записями `DEBT.md`; исключения
  `@typedoc` / `@doc` и примеров в `DEBT.md` актуальны.
- **Логирование.** Уровни, формат `"<контекст>: key=#{value} …"`, длинные литералы `Logger.*`
  и запрет `IO.puts` не противоречат 21: `trace_id` / `span_id` остаются в metadata, ПДн в
  вывод не попадают.
- **CQS и примеры.** Допустимое внутри `Transact.run`, load/save одной функцией и возвраты
  usecase приведены к app/10; формы `{:ok, {:accepted, id, version}}` и
  `{:ok, {:projected, view}}` исправлены. Пример `Error.domain` переписан на текущий
  keyword-конструктор.
- **Вендор-нейтральность.** В обоих файлах нет имён инструментов, путей и файлов инструкций
  конкретного агента.

Проверки: `make rules-check` — 26 файлов, нарушений нет; `make layout-check` — 628 файлов,
нарушений нет; `make spec-check` — 381 файл, нарушений нет. Код библиотеки и `CHANGELOG.md`
не менялись.
