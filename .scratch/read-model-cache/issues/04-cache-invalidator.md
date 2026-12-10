# 04: Инвалидатор по топикам outbox

**What to build:** разработчик объявляет `use Core.Cache.Invalidator, cache: <Cached>, topics: [...]`, и записи outbox
агрегатов гасят кеш: по id из заголовка `aggr_id` или целиком — по политике топика. Набор событий выводится из кодека
семейства топика вместе со старыми тегами `upcasts:`, чужой тег пропускается молча, битый id обрабатывается по
объявленной политике. Оператор видит счётчик инвалидаций по исходу.

**Blocked by:** 03 (маркерные поколения и инвалидация фасада)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Инвалидатор `use Core.Cache.Invalidator`»,
«Наблюдаемость»

- [x] Опции-литералы: `cache:`, `topics:`, `on_invalid_id:` (`:invalidate_all` по умолчанию или `:skip`).
- [x] Элемент `topics:` — `{Модуль outbox | "строка", opts}`; `policy: :id | :all` обязательна; `id:` — `:aggregate`
      (дефолт у топика-модуля: Prim ID агрегата кодека семейства, `new/1`), `:string`, `{Модуль, :функция}` →
      `{:ok, id} | :error`; у строкового топика при `:id` обязательна.
- [x] `events:` — `:all` (дефолт у топика-модуля: теги кодека через outbox → `__es_event__/0` → `__es_codec__/0` →
      `types/0` плюс ключи `__es_upcasts__/0`) или `{Кодек, :функция}`; у строкового топика обязательна; строки тегов и
      подмножество вне тегов кодека — `CompileError`.
- [x] Генерируются `topics/0`, `from_message/1`, `on_message/3`, все `defoverridable`; читаются только заголовки `name`
      и `aggr_id`.
- [x] `on_message`: чужой тег — `{:skip, :irrelevant_event}` без метрики и лога; `:all` — `invalidate_all/0`; `:id` —
      разбор id, неудача — `warning`, `:broken_id` и по политике `invalidate_all/0` или
      `{:skip, :invalid_aggregate_id}`; затем `invalidate/1`, её отказ — `invalidate_all/0`, отказ того — `{:error,
      %Error{}}`.
- [x] `Core.Cache.Telemetry.emit_invalidation/2`: событие `[:cache, :invalidation]`, `%{count: 1}`, metadata
      `%{cache: String.t(), result: :invalidated | :cleared | :broken_id}`; эмитит только инвалидатор.
      `Core.Cache.PromEx` — счётчик `invalidations_total` с метками `cache` и `result`.
- [x] Тесты через `Core.Outbox.Test.drain` с подписчиком из инвалидатора и событиями es-фикстуры: свежее значение после
      `drain`; чужой тег; подмножество; старый тег из `upcasts:`; битый `aggr_id` при обеих политиках; два топика с
      `:id` и `:all`; сбой кеша → полный сброс; незапущенный кеш — `:ok`; события телеметрии. `CompileError` —
      тестами компиляции; счётчик — в `Core.Cache.PromExTest`.
- [x] moduledoc инвалидатора; `21-observability.md` — событие инвалидации в словаре кеша.
- [x] CHANGELOG, «Новое»: инвалидатор и событие `[:cache, :invalidation]`.
- [x] `make` зелёный.

## Comments

Реализовано на ветке `ticket/04-invalidator`.

Что изменилось:

- `Core.Cache.Invalidator` — билдер: опции-литералы `cache:`, `topics:`, `on_invalid_id:`; элемент
  топика `{Модуль outbox | "строка", opts}` с обязательной `policy:`, `id:` (`:aggregate` по умолчанию
  у топика-модуля, `:string`, `{Модуль, :функция}`) и `events:` (`:all` по умолчанию — теги кодека
  семейства плюс ключи `__es_upcasts__/0`; `{Кодек, :функция}` с проверкой подмножества).
  Генерирует `cache/0`, `topics/0`, `from_message/1` (тело не читается) и `on_message/3`, все
  `defoverridable`; читаются только заголовки `name` и `aggr_id`.
- `on_message/3`: чужой тег — `{:skip, :irrelevant_event}` без метрики и лога; `:all` — полный сброс;
  `:id` — разбор по объявленному источнику, неудача — `warning`, `:broken_id` и по `on_invalid_id:`
  полный сброс либо `{:skip, :invalid_aggregate_id}`; отказ `invalidate/1` — `invalidate_all/0`,
  отказ и того — `{:error, %Error{}}` для повтора подписчика. Одна метрика на сообщение:
  `:invalidated`, `:cleared` (в том числе после отказного `invalidate/1`) или `:broken_id`.
- `Core.Cache.Telemetry.emit_invalidation/2` — событие `[:cache, :invalidation]`,
  `%{count: 1}`, metadata `%{cache: String.t(), result: :invalidated | :cleared | :broken_id}`;
  метка `cache` — `cache_name/0` фасада, та же строка, что у обращений.
- `Core.Cache.PromEx` — счётчик `invalidations_total` с метками `cache` и `result`.
- Тесты: `test/core/cache/invalidator_test.exs` (drain с подписчиком из инвалидатора: свежее
  значение, чужой тег без лога и метрики, подмножество, старый `upcasts:`-тег, битый `aggr_id`
  при обеих политиках, два топика `:id` + `:all`, строковый топик и `{Модуль, :функция}`,
  отказ `invalidate/1` → полный сброс, отказ обоих → мёртвое письмо, незапущенный кеш — `:ok`,
  телеметрия и переопределение функций); `test/core/cache/invalidator_compile_test.exs` —
  `CompileError` на форму опций, политику, `id:`, теги и не-литералы; `Core.Cache.PromExTest` —
  счётчик и `emit_invalidation/2`. Фикстуры — `test/support/cache_invalidator_fixture.ex`.
- Документы: moduledoc инвалидатора, словарь событий кеша в `docs/rules/21-observability.md`,
  CHANGELOG «Новое».

Отклонения:

- `topics/0` отдаёт `[{String.t(), [{:policy, :id | :all}]}]` — минимум, нужный дереву; `await:`
  (тикет 05) добавит свой ключ в этот же элемент, точка вставки — `invalidate/3` после разбора id.
- `events: {Кодек, :функция}` у топика-модуля проверяется по тегам кодека семейства (включая
  ключи `__es_upcasts__/0`), у строкового топика — по тегам указанного кодека.
- Функция `id:` вызывается с одним аргументом — строкой заголовка `aggr_id`.
