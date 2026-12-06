# 11: Тема 21 — наблюдаемость

**What to build:** Нормы метрик, трейсов, логов, словарей semconv, span-точек, `Core.External`,
алертов и `Core.Web.CriticalError` сверены с кодом, ADR-0028, ADR-0089, ADR-0099 и соседними
темами; протухшие имена метрик и обещания алертов устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Имена метрик, плагинов PromEx, атрибутов span и алертов совпадают с кодом: проверены
  `Core.Otel*`, `Core.External*`, `Core.*.PromEx`, `Core.PromEx.Safe`, `Core.PromEx.Dashboards`;
  расхождения — 11-01…11-05.
- [x] Правила «где span запрещён» и `record_error` не противоречат темам 12, 14, 17: сверены
  `14-events-outbox.md`, «Трассировка цепочки», `17-otp-concurrency.md`, «Mailbox и backpressure»
  и `12-errors.md`, «Чувствительные данные»; находок нет.
- [x] Раздел ПДн в выводе согласован с темой 23: значения в атрибутах и логах — 11-08.
- [x] Ссылки на темы 22 (алерты проекций) и 14 (outbox) живы и не дублируют нормы: 11-07.
- [x] Находки — ниже; спорное — `## Decisions`; правка app-яруса отмечена в `## CHANGELOG`.
- [x] `make rules-check` зелёный.

## Findings

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 11-01 | `docs/rules/21-observability.md:3` | протухший факт: область темы не называет `lib/core/prom_ex/**`, хотя раздел «Дашборды PromEx» нормирует его код | низкая | починено |
| 11-02 | `docs/rules/21-observability.md:36` | протухший факт: `opentelemetry_exporter` назван зависимостью библиотеки `only: :test`; в `mix.exs` её нет, `only: :test` — только `opentelemetry` | низкая | починено |
| 11-03 | `docs/rules/21-observability.md:174` | протухший факт: у исхода `exception` `error.type` обещан модулем исключения и для `exit` / `throw`; `Core.Otel.record_exception/3` ставит имя вида `exit` / `throw` | низкая | починено |
| 11-04 | `docs/rules/21-observability.md:319` | битая ссылка: теста «raise в decide роняет процесс» нет; тест называется «`<mode>`: raise в decide — исключение, записи нет, следующая команда работает» | низкая | починено |
| 11-05 | `docs/rules/21-observability.md:411` | протухший факт: «Gauge'и `mq_kafka_reader_*` снимает только владелец аренды» — `lease` отдаёт каждая нода с читателем, иначе `MqKafkaReaderNoLease` не сработает; владельцу принадлежат `lag_*` | средняя | починено |
| 11-06 | `docs/rules/app/21-observability.md:41` | коллизия с темой 17: провайдер `watch_list/0` назван источником `stream_readers/0`, `kafka_readers/0` и `caches/0`; это отдельные провайдеры `stream_readers:`, `kafka_readers:` и `sizes:` | средняя | починено |
| 11-07 | `docs/rules/app/21-observability.md:391` | протухший факт / коллизия с темой 22: «четыре алерта» проекций, в таблице нет `EsProjectionSignalLost`; в `22-projections.md`, «Эксплуатация» — пять | средняя | починено |
| 11-08 | `docs/rules/app/21-observability.md:517` | правило ↔ тема 23: в доп. данных службы учёта ошибок назван только `sensitive: true`; ПДн скрывает `personal: true` (`23-personal-data.md`, «Разметка») | средняя | починено |

## Decisions

Спорных находок нет: все расхождения однозначно решаются кодом, `mix.exs` и таблицами тем
17 и 22.

## CHANGELOG

Правка app-яруса — пункт в «Не выпущено», раздел «Новое»:

```markdown
- **App-ярус: наблюдаемость — алерты проекций и скрытие ПДн.** В
  `deps/core/docs/rules/app/21-observability.md` таблица алертов event sourcing дополнена
  `EsProjectionSignalLost` (пять алертов, а не четыре; условие — в
  `deps/core/docs/rules/22-projections.md`, «Эксплуатация»), скрытие значений в доп. данных
  службы учёта ошибок названо для Prim с `personal: true`, не только `sensitive: true`,
  а провайдеры `stream_readers:`, `kafka_readers:` и `sizes:` отделены от `watch_list/0`.
  Правка кода потребителя не требуется.
```

## Answer

Сверены оба яруса темы 21 с кодом `Core.Otel*`, `Core.External*`, `Core.*.PromEx`,
`Core.PromEx.Safe`, `Core.PromEx.Dashboards`, ADR-0028, ADR-0089, ADR-0099 и темами 12, 14,
17, 22, 23.

- `docs/rules/21-observability.md`: область дополнена `lib/core/prom_ex/**` (11-01); зависимость
  SDK от библиотеки описана по `mix.exs` (11-02); `error.type` для `exit` / `throw` приведён
  к `Core.Otel.record_exception/3` (11-03); ссылка на тест `raise в decide` исправлена (11-04);
  gauge `lease` отделён от owner-only `lag_*` (11-05).
- `docs/rules/app/21-observability.md`: провайдеры `stream_readers:`, `kafka_readers:` и
  `sizes:` отделены от `watch_list/0` (11-06); алертов проекций пять, добавлен runbook
  `EsProjectionSignalLost` (11-07); скрытие ПДн в доп. данных Sentry названо через
  `personal: true` (11-08).
- Имена метрик и алертов сверены с `Core.*.PromEx`: outbox, MQ Stream и Kafka, подписчик и DLQ,
  кеш, workers, внешние вызовы, резервы ключей и хранилище ключей совпадают; атрибуты span'ов
  `core.es.*`, `core.external.*`, `error.type`, `core.error.kind` и `peer.service` — с
  `Core.Otel.*`.
- Правила «где span запрещён» и `record_error` не противоречат темам 12, 14, 17: периодический
  опрос без span'а, span пачки проекции без родителя, доменный отказ не меняет статус,
  прикладная ошибка отмечается `record_error/1`. Дублей норм тем 14 и 22 нет: 14 владеет
  цепочкой outbox, 22 — условиями алертов проекций, 21 — их именами и runbook'ом.
- ПДн в выводе: значения в атрибутах и логах скрываются `personal: true` так же, как
  `sensitive: true`; отчёт о падении, `format_status/1` и `:upcast_raised` согласованы с темой 23.
- Вендор-специфичных имён и путей нет.
- `make rules-check`: 26 файлов, нарушений нет. `mix test test/scripts/rules_lint_test.exs` не
  прогонялся: зависимости в worktree не подняты. Код не менялся.
