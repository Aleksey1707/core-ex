# 06: Дерево кеша read-модели

**What to build:** приложение ставит в `children/0` каталога read-модели один корень `Core.Cache.ReadRepo.Supervisor`:
он поднимает Cachex фасада и подписчиков инвалидатора на RabbitMQ Stream с курсором на экземпляр, проверяет
конфигурацию на старте и отдаёт процессы под наблюдение. Кеш выключается тумблером корня, инвалидатор — подчинённым
тумблером, а кеш при этом остаётся. Инвалидатор на Kafka собрать нельзя.

**Blocked by:** 01 (Stream-читатель — сохранённый offset или запасной старт), 04 (инвалидатор по топикам outbox)

**Status:** ready-for-agent

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Дерево `Core.Cache.ReadRepo.Supervisor`»

- [ ] Опции: `cache:`, `enabled:`, `name:`, `invalidator:` — `module:`, `enabled:`, `subscriber_name:`, `instance:`,
      `reader:` (без `name:`, `topic:`, `subscriber_name:`, `initial_offset:`), `subscriber:` (без полей дерева и DLQ).
- [ ] `start_link/1` проверяет опции при любом `enabled:` — `ArgumentError`; при `enabled: true` ещё
      `Core.Cache.ensure_available!/0`, `Core.Config.cache!/1`, store реализует behaviour фасада, `cache()` инвалидатора
      — этот фасад, топики не пусты; при включённом инвалидаторе — `Core.Mq.Stream.ensure_available!/0` и разрешимая
      идентичность экземпляра. `enabled: false` — `:ignore` и `info`.
- [ ] Дети в `rest_for_one`: Cachex под `cache/0` фасада, затем `Core.PubSub.MqSubscriberReliable.Supervisor` с
      `enabled:` подчинённого тумблера; читатель каждого топика — всегда `Core.Mq.Stream.Reader` с
      `initial_offset: {:stored, :next}`; имена процессов — из `name:` дерева и топика.
- [ ] Курсор `"<subscriber_name>.<instance>"`; `instance:` по умолчанию — `node()` при `Node.alive?/0`, иначе
      обязательна; символы вне `^[a-zA-Z0-9._-]+$` → `_`; длина — в пределах `Core.Mq.SubscriberName`.
- [ ] `watch_list/1` и `stream_readers/1`: процесс Cachex и элементы дерева подписчиков; при выключенном корне — пусто.
- [ ] Тесты (`MqFake` вместо брокера, где нужен живой процесс): `ArgumentError` на каждую проверку; курсор из
      `instance:` и `node()`, санитизация, обязательность `instance:`; выключенный инвалидатор оставляет Cachex и фасад
      попадает в кеш; `watch_list/1` при обоих тумблерах. Prior art — `Core.PubSub.MqSubscriberReliable.SupervisorTest`.
- [ ] moduledoc дерева с примером объявления.
- [ ] CHANGELOG, «Новое»: дерево кеша.
- [ ] `make compile-no-optional` и `make` зелёные.
