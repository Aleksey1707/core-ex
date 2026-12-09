# 10: Extended reference Stream и Kafka

**What to build:** Reference получает tagged-сценарии RabbitMQ Stream и Kafka на живом брокере, не замедляя обычный детерминированный прогон.

**Blocked by:** 08 — Reference runtime consistency

**Status:** resolved

- [x] Сценарий RabbitMQ Stream проходит под существующим тегом.
- [x] Сценарий Kafka проходит под существующим тегом.
- [x] Обычный `make` и `make reference-check` не требуют живого брокера.
- [x] Отсутствие optional-клиентов по-прежнему проверяется обычным прогоном.
- [x] Расширенный сценарий использует те же публичные контракты адаптеров, что приложение.
- [x] Полный `make` и соответствующие tagged-прогоны зелёные.

## Answer

- `reference/mix.exs`: клиенты объявлены только для `:stream` (`rabbitmq_stream ~> 0.4.2`) и
  `:kafka` (`brod ~> 4.7`); в `:check`/`:test` они не компилируются, и обычный прогон остаётся
  проверкой сборки без optional-клиентов.
- `reference/config/stream.exs` и `kafka.exs`: отдельные БД `project_reference_stream`/
  `project_reference_kafka`, overlay выключенных outbox/проекций/процесса/реакции и живой
  `reader:` источника — `Core.Mq.Stream.Reader` с соединением `Core.Mq.Stream.Connection` или
  `Core.Mq.Kafka.Reader` с клиентом `:project_reference_kafka` и `Project.Infra.DAO`.
- `ProjectApp.Application`: соединение Stream/клиент `:brod` — дети перед
  `ProjectIngest.Source.Supervisor`; выбираются конфигурацией `:broker`, optional-модули закрыты
  `Code.ensure_loaded?/1`. В `:check`/`:test` детей брокера нет.
- `ProjectIngest.Source.Supervisor.reader/1` строит `Core.Mq.Topic` и `Core.Mq.SubscriberName`
  для живого читателя; брокер по-прежнему выбирается конфигурацией `reader:`.
- `check.exs`: `--tag rabbit_stream|kafka` (синоним `--only`). Tagged-прогон сбрасывает и
  мигрирует БД, создаёт топик Kafka одной партицией до старта, публикует внешнюю запись через
  `Core.Mq.Stream.Writer.put/2`/`Core.Mq.Kafka.Writer.put/2`, ждёт событие `order.placed` с
  пределом 30 с, прогоняет inline-проекцию и читает `Order.ReadRepo`. Проверяются непустые и
  совпадающие с деревом списки `ProjectApp.PromEx.Mq.stream_readers/0`/`kafka_readers/0` и
  отсутствие адаптеров другого брокера.
- `Makefile`: `make reference-stream` и `make reference-kafka` (поднять сервис, tagged-зависимость,
  пересоздать БД, `check.exs --tag`); `default` и pre-commit не меняются.
- `reference/README.md`: команды tagged-прогонов, их сценарий и отдельные БД.

Проверено: `make reference-check DOCKER=true` без брокера; `make reference-stream DOCKER=true`;
`make reference-kafka DOCKER=true` (включая повторный прогон с существующим топиком); полный
`make DOCKER=true`.

## CHANGELOG

### Новое

- Runnable reference проверяет RabbitMQ Stream и Kafka под тегами `make reference-stream` и
  `make reference-kafka`: внешняя запись публикуется публичным адаптером, её читает живой
  читатель `ProjectIngest`, заказ проходит inline-проекцию и чтение. Обычный `make
  reference-check` по-прежнему не требует брокера и проверяет сборку без optional-клиентов.
