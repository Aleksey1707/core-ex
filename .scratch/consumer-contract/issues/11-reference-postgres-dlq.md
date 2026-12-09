# 11: Reference Postgres DLQ и dlq_readers

**What to build:** Reference получает tagged-сценарий внешнего входа с Postgres DLQ: отклонение записи, сохранение в `mq_dlq`, перечитывание, возврат в обработку и наблюдение DLQ-читателя через `dlq_readers:`.

**Blocked by:** 02 — Базовые исправления контракта потребителя; 08 — Reference runtime consistency

**Status:** resolved

- [x] Отклонённая внешняя запись сохраняется в Postgres DLQ с причиной и позицией источника.
- [x] Перечитывание использует тот же обработчик и отдельный namespace подписчика.
- [x] Возврат записи из DLQ выполняется release/mix-задачей, а не ручным изменением статуса.
- [x] `<BC>.Supervision` передаёт `dlq_readers/0`, и gauge `mq_dlq_reader_pending` публикуется.
- [x] Сценарий выполняется под существующим тегом живой инфраструктуры.
- [x] Обычный `make` остаётся детерминированным.
- [x] Полный `make` и tagged-прогон зелёные.

## Answer

`ProjectIngest.Source.Supervisor` теперь передаёт дереву источника
`dlq_writer: {Core.Mq.Dlq.Writer, repo: Project.Infra.DAO, subscriber_name: ...}`; отказ входа
пишет в `mq_dlq` строку `dead` с `reason = "rejected"`, текстом ошибки `:ingest`, телом записи и
позицией источника.

Перечитывание — отдельное дерево `ProjectIngest.Dlq.Supervisor`: `Core.Mq.Dlq.Reader` на топике
источника с тем же `subscriber_name:`, те же `from_message`/`on_message`, но свой процесс
`ProjectIngest.Dlq.Subscriber` и свой `dlq_writer` для повторного отказа. `children/0`,
`watch_list/0` и `dlq_readers/0` источника склеивают оба дерева; провайдер
`ProjectApp.PromEx.Mq.dlq_readers/0` отдаёт их плагину `Core.Mq.PromEx`, gauge
`mq_dlq_reader_pending` публикуется для живого `Core.Mq.Dlq.Reader`.

`check.exs` получил фазу «postgres dlq»: очистка namespace, `{:reject}` → `dead` с причиной,
ошибкой и позицией `{2, 41}`, возврат `ProjectApp.Release.dlq_requeue/1` → `requeued`, повторное
отклонение тем же обработчиком (прежняя строка `processed`, новая `dead`), успешный возврат
валидной записи через `Core.Mq.Dlq.Writer.put/2` и release-задачу → заказ создан, строка
`processed`; telemetry-обработчик проверяет событие `[:prom_ex, :plugin, :mq, :dlq_reader, :pending]`.

`make reference-dlq` (`MIX_ENV=stream`, `--tag dlq`) повторяет сценарий на живом RabbitMQ Stream:
невалидная запись публикуется `Core.Mq.Stream.Writer`, живой читатель пишет `dead` с позицией
брокера, release-задача возвращает запись, дерево перечитывания в фоне снова отклоняет её.
Обычный `make reference-check` детерминирован: в тестовом overlay фоновый опрос дерева DLQ
выключен, цикл гоняется явным `run_once/1`.

Исправление после ревью: `repo:` деревьев DLQ приходит опцией компонента (`config/config.exs`),
`ProjectIngest` больше не держит `Project.Infra` в `deps` и не ссылается на `Project.Infra.DAO`
литералом в `lib/project_ingest/**` (`docs/rules/app/10-architecture.md`, «Boundary»).

## CHANGELOG

### Новое

- Reference получил сценарий Postgres DLQ внешнего входа: отклонённая запись сохраняется в
  `mq_dlq` с причиной и позицией источника, возвращается release-задачей
  `ProjectApp.Release.dlq_requeue/1` и перечитывается тем же обработчиком в отдельном дереве
  `ProjectIngest.Dlq.Supervisor`; `ProjectIngest.Source.Supervisor` объявляет `dlq_readers/0`, и
  gauge `mq_dlq_reader_pending` публикуется через `dlq_readers:` плагина `Core.Mq.PromEx`.
  Тег `dlq` (`make reference-dlq`) повторяет сценарий на живом RabbitMQ Stream, обычный
  `make reference-check` остаётся детерминированным.
