# Отказ outbox различает транспорт и запись

`Core.Outbox.Delivery.publish_many/2` возвращает `%Core.Outbox.Delivery.Failure{class, error}`:
`:transport` не расходует `attempts` записи, `:record` расходует и доходит до `:failed` по
`max_attempts`. Fail-stop и порядок очереди не меняются. Норма —
`docs/rules/14-events-outbox.md`, «Poller scheduling» и «Порядок доставки».

## Контекст

- До решения `attempts` инкрементился при резервации (`Record.reserve/4`), до вызова writer'а:
  одна резервация — одна попытка независимо от исхода. Недоступность брокера расходовала
  `max_attempts` наравне с неотправляемой записью, и потребитель обязан был держать окно
  `max_attempts` × backoff больше времени рестарта брокера (ADR-0002, «Остаточный риск»).
- `Delivery.publish_many/2` возвращал `%Error{}` без класса: поллер не мог отличить отказ
  `Mq.Writer` (брокер) от ошибки `to_message/1` или `Jason.encode` (запись).
- Долг был зафиксирован явно: `docs/rules/DEBT.md`, «Политика retry не различает транспорт
  и запись». ADR-0002 держал вариант классификации отложенным, не отвергнутым.
- `Delivery` — точка расширения потребителя (README): чужая реализация может вернуть старую
  форму, и её нельзя ломать без переходного периода.

## Рассмотренные варианты

- **4-tuple `{:error, index, class, error}`.** Не требует нового модуля, но форма результата
  хуже расширяется (`retry_after`, причина) и протекает в каждую реализацию `Delivery`.
  Отклонено: структура с `@enforce_keys` проверяется типами и читается на call site.
- **Optional-callback `Mq.Writer` о классе.** Класс решает writer, а не политика outbox;
  `:empty_body` у Kafka — отказ записи, `:publish_unconfirmed` — транспорта, но различие
  принадлежит очереди. Отклонено: контракт `Mq.Writer` остаётся прежним, классификация живёт
  в `Delivery.Mq`.
- **Инкремент в `reserve` + декремент в `release`.** Декремент в SQL ненадёжен при
  перехваченной аренде/fencing, а `release` не знает класса отказа; декремент пришлось бы
  проводить и для `:cycle_exit`, и для transport, и для хвоста пачки. Отклонено.
- **Оставить общую политику и поднять `max_attempts`.** Не различает причину: poison record
  повторяется дольше, а рестарт брокера всё равно уводит очередь в `:failed` при достаточной
  длительности. Отклонено — это и был долг.

## Решение

- Новый публичный `%Core.Outbox.Delivery.Failure{class: :transport | :record, error: %Core.Error{}}`;
  `publish/2` возвращает `Result.unit(Failure.t())`, `publish_many/2` —
  `{:error, index, Failure.t()}`.
- Классификация в `Delivery.Mq`: `to_message/1` (Topic/Key/headers) и `Jason.encode` —
  `:record`; отказ `Writer.put_many/2` — `:transport`, кроме кодов неотправляемой записи:
  `:invalid_body`, `:invalid_key`, `:invalid_headers`, `:encode_failed`
  (`Core.Mq.Stream.Codec`), Kafka `:kafka_publish_failed` с `detail: :empty_body` и кодов
  брокера, которыми отвергается сама запись: `CORRUPT_MESSAGE` (2) и `MESSAGE_TOO_LARGE` (10)
  — это `:record`. `:brod` отдаёт эти коды атомами (`:corrupt_message`, `:message_too_large`),
  поэтому `Delivery.Mq` понимает обе формы `detail: {:error_code, code}`.
  `:unknown_topic_or_partition`, `:client_down`, прочие `{:error_code, _}`,
  `:producer_setup_failed`, `:publish_unconfirmed` и неизвестные коды — `:transport`.
  При ошибке encode в середине пачки и провале публикации префикса возвращается ошибка
  writer'а: префикс важнее.
- `attempts` инкрементит только `Record.record_failure/4` (record-отказ); `Record.reserve/4`,
  `requeue/2` и `release/2` счётчик не меняют. Неразобранная кодеком строка
  (`Repo.Pg.fail_poisoned/2`) по-прежнему получает `:failed` SQL-инкрементом: структуры для
  неё нет, путь мимо `max_attempts` осознан.
- Fail-stop: префикс пачки — `published`; голова при `:transport` — `requeue` без `attempts`
  и `errors`, при `:record` — `record_failure` (`:new`/`:failed`); хвост — `requeue`.
  Терминальный `:failed` головы разблокирует хвост следующему циклу: порядок держится до
  терминального перехода, как и раньше.
- Поллер принимает и legacy `%Error{}` — как `%Failure{class: :record}`: прежняя семантика
  для чужих `Delivery`, transport-защиты у неё нет.
- Класс виден в логе (`class=transport|record`, префикс `"Outbox окончательно провален"`
  сохранён) и telemetry `[:outbox, :delivery, :failure]` (`%{count: 1}`,
  metadata `%{class, topic}`), на сбойную голову пачки. Новый counter —
  `outbox_delivery_failures_total{class, topic}`; существующие имена событий, метрик и
  алертов не меняются.

## Цена

- **Ломающий контракт доставки.** Потребитель с собственной реализацией `Delivery` обязан
  вернуть `%Failure{}` с классом, иначе его отказы трактуются как `:record` и расходуют
  `max_attempts`. Миграция — «было → стало» в `CHANGELOG.md`; codemod не нужен.
- **Смысл `max_attempts` и `errors` изменился.** `max_attempts` считает record-отказы,
  `errors` содержит только record-причины; transport-причина — лог/telemetry. Имена метрик и
  алертов прежние, но `OutboxFailedDelivery` теперь record-терминал, а сигнал затянувшегося
  transport-отказа — `OutboxOldestNewHigh`.
- **Старые строки не мигрируются.** `attempts`, накопленные transport-отказами до
  обновления, остаются в строке: первое окно после обновления может быть короче, и первый
  record-отказ способен сразу дать `:failed`. DDL нет — сброс `attempts` у `:new` при
  выкладке был бы необратимым вмешательством в очередь.
- **Падение цикла до `save_results` больше не расходует попытку.** Transport-защита
  достигнута ценой того, что запись, стабильно роняющая процесс (а не возвращающая ошибку),
  может повторяться неограниченно; её сигнал — `OutboxOldestNewHigh`, а не `:failed`.
- **Poison-строка** по-прежнему идёт мимо `max_attempts` и сразу получает `:failed`; класс
  `record` виден только в логе, в `errors` он не пишется.
