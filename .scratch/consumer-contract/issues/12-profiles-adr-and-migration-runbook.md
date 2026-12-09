# 12: Профили, ADR и миграционный runbook

**What to build:** Опубликованы поддерживаемые профили `app-crud`, `app-integration`, `app-es` с обязательным минимумом и расширениями. ADR фиксирует выбор `app-crud` по умолчанию. CHANGELOG и runbook миграции соответствуют проверенному reference.

**Blocked by:** 05 — Runnable reference app-crud; 06 — Reference app-es и асинхронная цепочка; 07 — Reference app-integration и внешний вход; 08 — Reference runtime consistency; 09 — Доказательство ручного failover outbox; 10 — Extended reference Stream и Kafka; 11 — Reference Postgres DLQ и dlq_readers

**Status:** ready-for-agent

- [ ] Три профиля описаны с обязательными возможностями, расширениями и ссылками на исполняемые сценарии.
- [ ] `app-crud` явно рекомендуется для нового небольшого приложения; `app-es` не назван универсальным.
- [ ] ADR фиксирует причины выбора профилей и условие появления `core-kernel`.
- [ ] Runbook обновления содержит сверку DDL, миграций приложения и проверку на чистой и существующей схеме.
- [ ] Runbook ручного failover содержит измеренный RTO и условие перехода к lease/leader election.
- [ ] CHANGELOG содержит все видимые потребителю изменения с «было → стало»; обязательных codemods нет.
- [ ] Manifest, `core-kernel`, saga и leader election отсутствуют в реализации и явно оставлены вне объёма.
- [ ] Полный `make` зелёный.
