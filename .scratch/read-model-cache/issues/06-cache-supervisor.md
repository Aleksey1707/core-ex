# 06: Дерево кеша read-модели

**What to build:** приложение ставит в `children/0` каталога read-модели один корень `Core.Cache.ReadRepo.Supervisor`:
он поднимает Cachex фасада и подписчиков инвалидатора на RabbitMQ Stream с курсором на экземпляр, проверяет
конфигурацию на старте и отдаёт процессы под наблюдение. Кеш выключается тумблером корня, инвалидатор — подчинённым
тумблером, а кеш при этом остаётся. Инвалидатор на Kafka собрать нельзя.

**Blocked by:** 01 (Stream-читатель — сохранённый offset или запасной старт), 04 (инвалидатор по топикам outbox)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Дерево `Core.Cache.ReadRepo.Supervisor`»

- [x] Опции: `cache:`, `enabled:`, `name:`, `invalidator:` — `module:`, `enabled:`, `subscriber_name:`, `instance:`,
      `reader:` (без `name:`, `topic:`, `subscriber_name:`, `initial_offset:`), `subscriber:` (без полей дерева и DLQ).
- [x] `start_link/1` проверяет опции при любом `enabled:` — `ArgumentError`; при `enabled: true` ещё
      `Core.Cache.ensure_available!/0`, `Core.Config.cache!/1`, store реализует behaviour фасада, `cache()` инвалидатора
      — этот фасад, топики не пусты; при включённом инвалидаторе — `Core.Mq.Stream.ensure_available!/0` и разрешимая
      идентичность экземпляра. `enabled: false` — `:ignore` и `info`.
- [x] Дети в `rest_for_one`: Cachex под `cache/0` фасада, затем `Core.PubSub.MqSubscriberReliable.Supervisor` с
      `enabled:` подчинённого тумблера; читатель каждого топика — всегда `Core.Mq.Stream.Reader` с
      `initial_offset: {:stored, :next}`; имена процессов — из `name:` дерева и топика.
- [x] Курсор `"<subscriber_name>.<instance>"`; `instance:` по умолчанию — `node()` при `Node.alive?/0`, иначе
      обязательна; символы вне `^[a-zA-Z0-9._-]+$` → `_`; длина — в пределах `Core.Mq.SubscriberName`.
- [x] `watch_list/1` и `stream_readers/1`: процесс Cachex и элементы дерева подписчиков; при выключенном корне — пусто.
- [x] Тесты (`MqFake` вместо брокера, где нужен живой процесс): `ArgumentError` на каждую проверку; курсор из
      `instance:` и `node()`, санитизация, обязательность `instance:`; выключенный инвалидатор оставляет Cachex и фасад
      попадает в кеш; `watch_list/1` при обоих тумблерах. Prior art — `Core.PubSub.MqSubscriberReliable.SupervisorTest`.
- [x] moduledoc дерева с примером объявления.
- [x] CHANGELOG, «Новое»: дерево кеша.
- [x] `make compile-no-optional` и `make` зелёные.

## Comments

Реализовано на ветке `ticket/06-supervisor`; влит `feature/read-model-cache` (включая тикет 05)
до финальной проверки.

Что изменилось:

- `Core.Cache.ReadRepo.Supervisor` — дерево кеша: `rest_for_one` из Cachex под `cache/0` фасада и
  `Core.PubSub.MqSubscriberReliable.Supervisor` с `enabled:` подчинённого тумблера. На каждый
  топик `Invalidator.topics/0` — `Core.Mq.Stream.Reader` с `initial_offset: {:stored, :next}`;
  модуль читателя не выбирается, Kafka-инвалидатор невозможен по построению. Имена процессов —
  `Module.concat` из `name:` дерева и топика (`<name>.Reader.<topic>`, `<name>.Subscriber.<topic>`,
  дерево подписчиков — `<name>.Subscriber`).
- Опции проверяются схемой и вручную при любом `enabled:` (`ArgumentError`). При `enabled: true` —
  `Core.Cache.ensure_available!/0`, `Core.Config.cache!/1`, behaviour store (по `@behaviour`
  фасада и его `behaviour_info(:callbacks)`), `cache()` инвалидатора = фасад, непустые топики; при
  включённом инвалидаторе — `Core.Mq.Stream.ensure_available!/0` и разрешимая идентичность
  экземпляра. `enabled: false` — `:ignore` и `info`; выключенный инвалидатор — `info` и кеш без
  подписчиков.
- Курсор `"<subscriber_name>.<instance>"`: `instance:` по умолчанию `node()` при `Node.alive?/0`,
  иначе `ArgumentError`; недопустимые символы заменяются на `_`, длина проверяется
  `Core.Mq.SubscriberName`.
- `watch_list/1` и `stream_readers/1` отдают Cachex и элементы дерева подписчиков, фильтруя по
  обоим тумблерам. `topics/0` читается терпимо: из элемента берутся только топик и его имя, ключи
  `policy:`/`await:` дереву не нужны — тест на `await:` есть.
- Тесты — `test/core/cache/read_repo/supervisor_test.exs` (25, `async: false`): старт и порядок,
  чтение фасада через Cachex, отключённые корень и инвалидатор, `child_spec`, курсор из
  `instance:`/`node()`, санитизация, длина, `ArgumentError` на каждую проверку, `watch_list/1`
  при обоих тумблерах, `stream_readers/1`. Читатель поднимается с фейковым Stream-соединением
  в тесте — `MqFake` не понадобился: модуль читателя всегда `Core.Mq.Stream.Reader`.

Отклонения:

- `name:` — атом (или отсутствует: имя дерева = модуль фасада). Имена процессов строятся
  `Module.concat` из доверенного конфига, поэтому `via`/`global` в `name:` не принимаются.
- `watch_list/1` и `stream_readers/1` проверяют опции целиком, включая разрешимость `instance:`
  при включённом инвалидаторе: они зовутся из `children/0`/`watch_list/0` на старте приложения,
  где конфиг уже собран.
- Метка Cachex в `watch_list/1` — `cache:<фасад>`, элементы подписчиков — метки их дерева
  (`mq_reader:<фасад>:<топик>`, `mq_subscriber:<фасад>:<топик>`).

Проверки: `make compile-no-optional` и `DOCKER=true MIX_TEST_PARTITION=9 make` зелёные
(3924 passed, 10 excluded). `SKIP=mix-test` при коммитах: pre-commit гоняет полный `make`; на одном
прогоне без `MIX_TEST_PARTITION=9` упал один тест полного набора (не из кеша; повторные прогоны и
финальный `make` зелёные), поэтому тестовый шаг хука пропущен и заменён полным `make` перед
коммитом.
