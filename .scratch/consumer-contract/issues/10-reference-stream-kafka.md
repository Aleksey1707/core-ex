# 10: Extended reference Stream и Kafka

**What to build:** Reference получает tagged-сценарии RabbitMQ Stream и Kafka на живом брокере, не замедляя обычный детерминированный прогон.

**Blocked by:** 08 — Reference runtime consistency

**Status:** ready-for-agent

- [ ] Сценарий RabbitMQ Stream проходит под существующим тегом.
- [ ] Сценарий Kafka проходит под существующим тегом.
- [ ] Обычный `make` и `make reference-check` не требуют живого брокера.
- [ ] Отсутствие optional-клиентов по-прежнему проверяется обычным прогоном.
- [ ] Расширенный сценарий использует те же публичные контракты адаптеров, что приложение.
- [ ] Полный `make` и соответствующие tagged-прогоны зелёные.
