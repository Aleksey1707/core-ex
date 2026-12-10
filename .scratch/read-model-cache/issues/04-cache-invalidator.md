# 04: Инвалидатор по топикам outbox

**What to build:** разработчик объявляет `use Core.Cache.Invalidator, cache: <Cached>, topics: [...]`, и записи outbox
агрегатов гасят кеш: по id из заголовка `aggr_id` или целиком — по политике топика. Набор событий выводится из кодека
семейства топика вместе со старыми тегами `upcasts:`, чужой тег пропускается молча, битый id обрабатывается по
объявленной политике. Оператор видит счётчик инвалидаций по исходу.

**Blocked by:** 03 (маркерные поколения и инвалидация фасада)

**Status:** ready-for-agent

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Инвалидатор `use Core.Cache.Invalidator`»,
«Наблюдаемость»

- [ ] Опции-литералы: `cache:`, `topics:`, `on_invalid_id:` (`:invalidate_all` по умолчанию или `:skip`).
- [ ] Элемент `topics:` — `{Модуль outbox | "строка", opts}`; `policy: :id | :all` обязательна; `id:` — `:aggregate`
      (дефолт у топика-модуля: Prim ID агрегата кодека семейства, `new/1`), `:string`, `{Модуль, :функция}` →
      `{:ok, id} | :error`; у строкового топика при `:id` обязательна.
- [ ] `events:` — `:all` (дефолт у топика-модуля: теги кодека через outbox → `__es_event__/0` → `__es_codec__/0` →
      `types/0` плюс ключи `__es_upcasts__/0`) или `{Кодек, :функция}`; у строкового топика обязательна; строки тегов и
      подмножество вне тегов кодека — `CompileError`.
- [ ] Генерируются `topics/0`, `from_message/1`, `on_message/3`, все `defoverridable`; читаются только заголовки `name`
      и `aggr_id`.
- [ ] `on_message`: чужой тег — `{:skip, :irrelevant_event}` без метрики и лога; `:all` — `invalidate_all/0`; `:id` —
      разбор id, неудача — `warning`, `:broken_id` и по политике `invalidate_all/0` или
      `{:skip, :invalid_aggregate_id}`; затем `invalidate/1`, её отказ — `invalidate_all/0`, отказ того — `{:error,
      %Error{}}`.
- [ ] `Core.Cache.Telemetry.emit_invalidation/2`: событие `[:cache, :invalidation]`, `%{count: 1}`, metadata
      `%{cache: String.t(), result: :invalidated | :cleared | :broken_id}`; эмитит только инвалидатор.
      `Core.Cache.PromEx` — счётчик `invalidations_total` с метками `cache` и `result`.
- [ ] Тесты через `Core.Outbox.Test.drain` с подписчиком из инвалидатора и событиями es-фикстуры: свежее значение после
      `drain`; чужой тег; подмножество; старый тег из `upcasts:`; битый `aggr_id` при обеих политиках; два топика с
      `:id` и `:all`; сбой кеша → полный сброс; незапущенный кеш — `:ok`; события телеметрии. `CompileError` —
      тестами компиляции; счётчик — в `Core.Cache.PromExTest`.
- [ ] moduledoc инвалидатора; `21-observability.md` — событие инвалидации в словаре кеша.
- [ ] CHANGELOG, «Новое»: инвалидатор и событие `[:cache, :invalidation]`.
- [ ] `make` зелёный.
