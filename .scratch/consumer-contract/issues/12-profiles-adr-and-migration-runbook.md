# 12: Профили, ADR и миграционный runbook

**What to build:** Опубликованы поддерживаемые профили `app-crud`, `app-integration`, `app-es` с обязательным минимумом и расширениями. ADR фиксирует выбор `app-crud` по умолчанию. CHANGELOG и runbook миграции соответствуют проверенному reference.

**Blocked by:** 05 — Runnable reference app-crud; 06 — Reference app-es и асинхронная цепочка; 07 — Reference app-integration и внешний вход; 08 — Reference runtime consistency; 09 — Доказательство ручного failover outbox; 10 — Extended reference Stream и Kafka; 11 — Reference Postgres DLQ и dlq_readers

**Status:** resolved

- [x] Три профиля описаны с обязательными возможностями, расширениями и ссылками на исполняемые сценарии.
- [x] `app-crud` явно рекомендуется для нового небольшого приложения; `app-es` не назван универсальным.
- [x] ADR фиксирует причины выбора профилей и условие появления `core-kernel`.
- [x] Runbook обновления содержит сверку DDL, миграций приложения и проверку на чистой и существующей схеме.
- [x] Runbook ручного failover содержит измеренный RTO и условие перехода к lease/leader election.
- [x] CHANGELOG содержит все видимые потребителю изменения с «было → стало»; обязательных codemods нет.
- [x] Manifest, `core-kernel`, saga и leader election отсутствуют в реализации и явно оставлены вне объёма.
- [x] Полный `make` зелёный.

## Answer

- `docs/rules/app/24-profiles.md` — три профиля (`app-crud`, `app-integration`, `app-es`),
  матрица обязательных и опциональных возможностей, обязательное для любого профиля и
  исполняемые сценарии `reference/check.exs`/tagged-целей. `app-crud` — рекомендация по
  умолчанию, `app-es` — на агрегат. Файл добавлен в таблицу нумерации `docs/rules/app/00-index.md`;
  `docs/rules/00-index.md` уточняет, что номер `24` принадлежит app-ярусу. Правок доставки и
  карты скиллов не требуется: у app-only тем скилла нет.
- `docs/adr/0108-app-profiles.md` — ADR с контекстом, отвергнутыми вариантами (полный профиль,
  `core-kernel`, manifest/`Core.Composition`, второй DSL, `app-es` по умолчанию), решением и
  последствиями; условие `core-kernel` — второй потребитель с другим runtime-контрактом или
  сборкой и отдельный ADR. Manifest, `Core.Composition`, полный `Core.Runtime`, `core-kernel`,
  legacy/umbrella, saga/process manager, leader election/lease, codemods и переименование
  приложений явно вне объёма.
- `docs/agents/release-check.md` — обязательный `make reference-check` до релиза и tagged-цели
  `reference-stream`/`reference-kafka`/`reference-dlq`; DDL-проверка связана с reference и не
  дублируется. `docs/rules/app/18-migrations.md`, «Таблицы библиотеки» — ссылка на фазы
  чистой установки и ожидающей аддитивной миграции. `docs/rules/app/14-events-outbox.md`,
  «Ручной failover поллера» — измеренный RTO 14–15 мс на локальной `project_reference_check`
  (условия — `reference/README.md`) и условие перехода к lease/leader election.
- `CHANGELOG.md` — сводный внос волны: пункты 02 (context_factory и `dlq_readers/0`, условный
  Secret), 04 (transport/record, `attempts`, смысл метрик, telemetry), 05–11 (runnable reference,
  профили `app-es` и `app-integration`, согласованность, failover, Stream/Kafka, Postgres DLQ)
  и 12 (профили/ADR/reference-команды, runbook выпуска и миграций). Существующие записи не
  дублированы, обязательных codemods нет.
- `reference/README.md` — ссылка на норму профилей, фазы `check.exs` и все четыре команды
  (`reference-check`, `reference-stream`, `reference-kafka`, `reference-dlq`); разделы failover
  и DLQ не переписаны.
- Проверки: `make boundary-check rules-check layout-check spec-check format-check`,
  `make release-check`, `make reference-check DOCKER=true`, полный `make DOCKER=true` — зелёные.
