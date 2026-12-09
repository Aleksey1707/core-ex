# 09: Доказательство ручного failover outbox

**What to build:** Reference проверяет ручной перенос активного outbox-поллера: старый владелец остановлен, новый продолжил доставку, порядок сохранён, второй активный поллер не появился, время восстановления измерено.

**Blocked by:** 04 — Классификация отказов outbox; 08 — Reference runtime consistency

**Status:** resolved

- [x] Остановка старого поллера и запуск нового не теряют записи и не требуют `requeue`.
- [x] В любой момент активен не более чем один поллер.
- [x] Накопленная очередь доставляется в прежнем порядке.
- [x] Время восстановления измерено и записано вместе с условиями сценария.
- [x] Runbook описывает те же шаги, что исполняет reference-сценарий.
- [x] При неприемлемом RTO или нарушении порядка результат явно указывает на отдельное решение о lease/leader election.
- [x] Встроенная leader election не реализуется.
- [x] `make` зелёный.

## Answer

Добавлена фаза `check.exs` «failover outbox: перенос активного поллера» (после профилей, до
остановки приложения) и fake writer `ProjectTest.OutboxWriter` в `reference/test/support`:
`Core.Mq.Writer` без брокера, публикации уходят владельцу (`owner:`) сообщением
`{:outbox_published, ProjectTest.OutboxWriter, messages}`. `delay_ms:` задерживает ответ на
пачку, чтобы старый поллер не успел забрать очередь целиком до `Supervisor.stop/1`.

Сценарий: в `project_reference_check` вставляются 6 записей `Core.Outbox.Record.new` топика
`reference.failover` с `seq` 1…6; поднимается старое дерево (`batch_size: 2`,
`idle_min_ms: 10`, `poll_interval_ms: 50`, `lock_duration_seconds: 1`, `max_attempts: 10`,
`cluster_query: nil`); после первой публикации дерево останавливается, `t0` — момент
остановки; поднимается новое дерево с тем же именем и новым writer'ом; первая публикация
нового даёт RTO. Проверено: `seq` 1…6 без пропусков и повторов (`old_published=2`,
`new_published=4`), `:failed == 0`, `attempts == 0` и `errors = []` (requeue не вызывался),
второй `start_link` → `{:error, {:already_started, _}}`, в дереве по одному writer/poller/cleaner,
после остановки все процессы завершены. Порог сценария 5 000 мс; при его превышении или
нарушении порядка фаза падает с явным сообщением, что нужен отдельный ADR о lease/leader
election с fencing. Leader election не реализовывалась, `lib/core/**` не менялся.

Измерено 2026-12-09, три прогона подряд: **RTO = 14–15 мс** (15, 15, 14) при 6 записях,
`batch_size: 2`, `idle_min_ms: 10`, `poll_interval_ms: 50`, `lock_duration_seconds: 1`,
`old_published=2`, `new_published=4`, локальная `project_reference_check` (Postgres из
`deploy/infra`). Значение — факт прогона, не универсальный порог. Измерение и условия
записаны в `reference/README.md`, раздел «Failover outbox»; шаги runbook — в
`docs/rules/app/14-events-outbox.md`, «Ручной failover поллера».

## CHANGELOG

### Новое

- `make reference-check` проверяет ручной failover активного outbox-поллера: старый владелец
  остановлен, новый продолжил доставку без `requeue`, порядок сохранён, второй активный
  поллер не поднимается, RTO измерен и напечатан вместе с условиями. Fake writer
  `ProjectTest.OutboxWriter` в reference принимает пачку без живого брокера.
- Runbook «Ручной failover поллера» в `app/14-events-outbox.md`: остановка старого владельца,
  запуск нового с `OUTBOX_ENABLED=true`, проверки `queue_counts/0`, порядка по
  `created_at, id` и RTO; условие перехода к lease/leader election при неприемлемом RTO или
  нарушении порядка.
