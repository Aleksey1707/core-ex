# Кеширование

- **Область.** `lib/project/domain/<bc>/<read_model>/read_repo/{cached,invalidator}.ex` и те же
  файлы у ReadRepo актора, ключи `config :project, <ReadRepo>.Cached` (`store:`, `ttl_ms:`) и
  `config :project, Core.Cache.ReadRepo.Supervisor` (тумблеры и опции дерева), провайдер
  размеров в PromEx приложения.
- **Читать перед.** Включением кеша на read-репозитории; правкой `.Cached`, `.Invalidator`, их
  конфигурации и тумблеров; переносом рукописного кеша на фасад библиотеки.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Кеш — фасад поверх read-пути, а не слой хранения. Здесь — кеш read-модели; кеш технического
состояния (сессии, журнал прогонов) живёт в компоненте владельца — в каталоге агрегата контекста
или в подсистеме — и нормируется `10-architecture.md`, «Состав контекста». Подсистему даёт
библиотека: `use Core.Cache.ReadRepo` (фасад), `use Core.Cache.Invalidator` (инвалидатор) и
`Core.Cache.ReadRepo.Supervisor` (дерево). Приложение объявляет два модуля и ставит дерево; свой
фасад, инвалидатор или супервизор кеша MUST NOT.

## Когда кешировать

- Кешировать MAY **только** `<ReadModel>.ReadRepo` (read-путь): он собран `use Core.Repo,
  only: :read` и объявляет `get/4`. Read-репозиторий состояния на версии
  (`use Core.Es.Aggregate.ReadRepo`, `get_at`) не кешируется — фасад отвергает его на сборке.
- В кеше лежит `<ReadModel>.View` либо другая иммутабельная структура из примитивных значений
  (`13-repos.md`), не агрегат. Read-модель без таблицы, которую не отдаёт граница, MAY кешировать
  своё неизменяемое доменное значение (`13-repos.md`, «Read-модель»).
- Write-репозиторий MUST NOT знать про кеш; usecases команд кеш не зовут. Инвалидацию по
  событию делает инвалидатор, а не команда.
- `default_filters` кешируемого репозитория MUST NOT зависеть от `%Context{}` без ACL-скоупа
  в ключе; context-зависимый фильтр MAY быть, только если ACL-скоуп входит в ключ
  («ACL и ключ кеша»).
- Negative caching MUST NOT: `not_found` и любой `{:error, _}` от store в кеш не кладётся —
  иначе чтение сразу после создания зафиксирует отсутствие записи на весь TTL, и событийная
  инвалидация не поможет: события по несуществовавшему id не было.
- Read-модель, чьё View отдаётся после `Projection.awaited/3`, `awaited/4` или `await/3`
  (`:projected` или запрос `ReadRepo` с `wait:`), MUST NOT кешироваться: событийная инвалидация
  идёт через очередь и не обязана опережать ожидание, поэтому GET клиента увидел бы снимок до
  инвалидации (`deps/core/docs/rules/22-projections.md`, «Read-after-write»; `15-web-api.md`,
  «Ожидание проекции»). Исключение — read-модель на проекции, которую кешируют и чей инвалидатор
  сам ждёт проекцию (`await:` у топика): её View команды не отдают.

### ACL и ключ кеша

Ключ `{Фасад, id}` актора не содержит. Если у репозитория есть context-зависимый фильтр, запись,
положенную одним пользователем, получит любой другой: кеш ответит раньше, чем запрос дойдёт до
`where`.

| Ситуация | Что делать |
|---|---|
| `default_filters` context-независимы (`not_deleted`, `dynamic(true)`) | кешировать можно, ключ `{Фасад, id}` |
| есть context-зависимый фильтр (скоуп по владельцу) | `scope:` фасада: ACL-скоуп входит в ключ `{Фасад, id, scope}` |

SHOULD кешировать репозиторий без ACL-фильтров, а проверку доступа делать в usecase
(`10-architecture.md`).

```elixir
# хорошо — ACL-скоуп входит в ключ: запись одного пользователя не получит другой
defmodule Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached do
  use Core.Cache.ReadRepo,
    behaviour: Project.Domain.<BC>.<ReadModel>.ReadRepo,
    scope: {Project.Domain.<BC>.<ReadModel>.Acl, :scope}
end

# контекст и opts без :store; результат входит в ключ
def scope(%Core.Context{} = context, _opts), do: context.actor_id
```

### Чек-лист перед включением

1. ReadRepo — `use Core.Repo, only: :read` с `get/4`, а не состояние на версии; `default_filters`
   не зависят от `%Context{}` без ACL-скоупа в ключе.
2. `{:error, _}` и `not_found` от store в кеш не попадают — это держит фасад, а не тест
   потребителя.
3. Инвалидатор подписан на топики всех агрегатов, из которых собрано значение, и включён в dev и
   prod; у read-модели на проекции топик объявляет `await:` этой проекции.
4. Метка кеша — строка `cache_name/0` фасада, одна и та же в событиях обращений, инвалидаций и в
   провайдере размеров; провайдер `sizes:` добавлен в PromEx приложения (`21-observability.md`).
5. Процессы дерева кеша попали в `watch_list/0` контекста, читатели инвалидатора — в
   `stream_readers/0`, имена кешей — в `caches/0` (`17-otp-concurrency.md`, «Объявления
   контекста»).
6. Контрактный тест behaviour прогоняется и на `.Pg`, и на `.Cached` (`19-testing.md`, «Кеш»).
7. У View с ПДн задан TTL: кеш View с ПДн без TTL MUST NOT. Событие уничтожения ключа в брокер не
   идёт и называет субъекта, а не id строки, поэтому инвалидатор его не видит, и кеш отстаёт от
   уничтожения ключа до TTL (`deps/core/docs/rules/22-projections.md`, «Персональные данные»).
   Таблицы read-модели чистит проекция, кеш живёт до TTL (`23-personal-data.md`, «Usecase
   уничтожения»).
8. Read-модель, чьё View отдаётся после `Projection.awaited/3`, `awaited/4` или `await/3`
   (`:projected` или запрос `ReadRepo` с `wait:`), не кешируется — MUST NOT.
9. Выгода доказана замером (`20-agreements.md`, «Решения о производительности»): сценарий
   `bench/<read_model>_cache_bench.exs` меряет чтение `.Pg`, попадание `.Cached` и промах
   `.Cached` с записью в кеш. По ним считается точка безубыточности — доля попаданий, ниже
   которой `.Cached` медленнее `.Pg`: `(miss − pg) / (miss − hit)`. Она идёт в коммит включения
   ожиданием. Доля попаданий после выкладки — `hit` к сумме `hit`, `miss` и `expired` в
   `project_prom_ex_cache_requests_total`: отказы кеша и store в формулу не входят и долю не
   занижают. Доля устойчиво ниже точки безубыточности — `.Cached` SHOULD снимать.

```elixir
# плохо — View с ПДн без ttl_ms: после уничтожения ключа кеш отдаёт ПДн бессрочно
config :project, Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
  store: Project.Domain.<BC>.<ReadModel>.ReadRepo.Pg

# хорошо
config :project, Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
  store: Project.Domain.<BC>.<ReadModel>.ReadRepo.Pg,
  ttl_ms: :timer.minutes(10)
```

## Фасад кеша

Новый кеш MUST объявляться фасадом библиотеки: одна строка `use` даёт поведение, ключи,
поколения и разбор отказов, которые рукописный `.Cached` повторял с ошибками.

```elixir
defmodule Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached do
  use Core.Cache.ReadRepo,
    behaviour: Project.Domain.<BC>.<ReadModel>.ReadRepo
end
```

- Фасад реализует тот же `@behaviour`, что и ReadRepo, поэтому подмена реализации
  в `Core.Config.repo!/1` не меняет usecases; остальные методы behaviour он делегирует в store.
- Через кеш идёт только `get/4` и `get!/4` при `version == :current` и `opts` из списка, который
  не меняет данные (`:store`, `:timeout`, `:log`, `:telemetry_options`). `%Version{}`, `get_many`,
  `list`, `page`, `find_many`, `exists?`, `exists_all?`, `count` и вызов с другим ключом `opts`
  (например, `prefix:`) идут в store мимо кеша.
- `get!/4` — `raise Core.Exc` на `{:error, %Error{}}` от `get/4` фасада, как у `.Pg`: поведение
  не зависит от того, попал ли запрос в кеш.
- `:store` — тестовая подмена store на один вызов; фасад вырезает его до делегирования.
- Фасад захватывает контекст OTel и метаданные Logger вызывающего и восстанавливает их внутри
  fallback: Cachex выполняет его в процессе Courier, и без этого span store оторвался бы от
  трейса запроса. Ожидание в Courier — `GenServer.call` с `:infinity`; его ограничивает только
  таймаут store.
- `invalidate/1` и `invalidate_all/0` — публичный API гашения; `cache/0` — атом процесса Cachex
  (`<Фасад>.Cache`); `cache_name/0` — метка телеметрии (`inspect(cache())`).

```text
Usecases (read) → ReadRepo (behaviour)
                        ↓ Core.Config.repo!/1
                 ReadRepo.Cached
                        ↓ store:
                 ReadRepo.Pg
```

Фасад, инвалидатор и опции дерева MUST лежать в каталоге своей read-модели, под её ReadRepo
(`13-repos.md`, «Read-модель»): кеш переезжает и удаляется вместе с ней. Своего
`<ReadRepo>.Supervisor` у приложения MUST NOT — дерево ставит библиотека (`17-otp-concurrency.md`,
«Дерево кеша read-модели»).

## Инвалидация

- `invalidate/1` делает **недоступными все ACL-скоупы** id: удаляется маркер поколения, и
  значения `{Фасад, id, scope}` перестают совпадать с ним. Физически они доживают до TTL, но
  прочитать их нельзя. «Удалить все ключи id» — не норма: перечислять скоупы фасаду нечем.
- `invalidate_all/0` — для изменения произвольного множества ключей: полный сброс. Межагрегатное
  событие, у которого нет id этого агрегата, гасит кеш целиком, а не чужой ключ.
- Обновлять кеш из нагрузки события MUST NOT: доставка at-least-once, порядок между топиками не
  гарантирован, и нагрузка может прийти устаревшей. `invalidate/1` и `invalidate_all/0` только
  гасят.
- TTL — safety net поверх событийной инвалидации, а не основной механизм.
- Ключ всегда несёт модуль-владелец; шарить ключи между разными репозиториями MUST NOT.
- Гонку «чтение началось до инвалидации, запись в кеш завершилась после» закрывает фасад
  маркерными поколениями: значение несёт токены поколения и сверяется с ними и на попадании, и
  после промаха. Свой `Cachex.fetch` вокруг store MUST NOT — он воспроизводит ту же гонку.

## Инвалидатор

```elixir
defmodule Project.Domain.<BC>.<ReadModel>.ReadRepo.Invalidator do
  use Core.Cache.Invalidator,
    cache: Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
    topics: [
      {Project.Domain.<BC>.<Aggregate>.Outbox, policy: :id},
      {"<bc>.audit", policy: :all, events: {Project.Domain.<BC>.<Aggregate>.Event.Codec, :audit_tags}}
    ]
end
```

- Элемент `topics:` — `{Модуль outbox | "строка", opts}`. Топик своего приложения MUST браться
  модулем `<Aggregate>.Outbox`, а не литералом (`14-events-outbox.md`, «Топики и запись в
  очередь»); строковый топик — только чужой или интеграционный, и тогда `id:` и `events:`
  обязательны.
- Набор событий топика-модуля по умолчанию выводится из кодека семейства: `types/0` плюс ключи
  `__es_upcasts__/0`. Отдельный список имён `<Aggregate>.Event.names()` MUST NOT: его в библиотеке
  нет, а локальный список расходится с кодеком и пропускает переопубликованные старые теги.
  Новое событие агрегата начинает инвалидировать кеш без правки инвалидатора.
- Сузить набор MAY `{Кодек, :функция}` с подмножеством wire-тегов: тег вне кодека — `CompileError`
  на сборке, чужой тег пропускается без метрики и лога.
- `policy:` обязательна: `:id` гасит id из заголовка `aggr_id`, `:all` — весь кеш.
  `id: :aggregate` (по умолчанию у топика-модуля) разбирает заголовок Prim ID агрегата из кодека
  семейства, поэтому ключ инвалидации совпадает с ключом `get/4`; `:string` берёт значение как
  есть; `{Модуль, :функция}` возвращает `{:ok, id} | :error`.
- Битый или отсутствующий `aggr_id` — `warning`, событие `:broken_id` и политика `on_invalid_id:`:
  `:invalidate_all` (по умолчанию) сбрасывает кеш целиком, `:skip` пропускает сообщение. По
  умолчанию потерянная инвалидация не оставляет устаревшее значение до TTL.
- Read-модель на проекции MUST объявлять `await: <Проекция>` у топика: инвалидация идёт не
  раньше, чем чекпоинт проекции догнал последнее событие потока. Иначе инвалидация, пришедшая
  раньше commit'а проекции, перечитает старую строку и закеширует её на весь TTL.
  `await:` допустим только у топика-модуля с `id: :aggregate`, и агрегат топика должен быть среди
  агрегатов проекции — иначе `CompileError`.
- Отказ ожидания (таймаут `await_timeout_ms:`, по умолчанию 5 000 мс, или пересборка) —
  `{:error, %Error{}}` с ошибкой ожидания в cause: инвалидации нет, подписчик повторит сообщение.
  DLQ у инвалидатора нет — выброшенная инвалидация потеряна, переигрывать её незачем.
- Незапущенный кеш — успех: `invalidate/1` и `invalidate_all/0` возвращают `:ok`, гасить нечего.
  Отказ `invalidate/1` — попытка `invalidate_all/0`, её отказ — `{:error, %Error{}}` и повтор.
- Инвалидатор читает только заголовки `name` и `aggr_id`; тело события не разбирается.
- Сгенерированные `cache/0`, `topics/0`, `from_message/1`, `on_message/3` — `defoverridable`:
  редкий случай закрывается в своём модуле без отказа от `use`.

## Логирование и метрики

| Компонент | Уровень | Когда |
|---|---|---|
| `Cached` | `debug` | каждый исход: `hit`, `miss`, `store_error`, `cache_error` |
| `Invalidator` | `debug` | успешная инвалидация по событию (`invalidated`, `cleared`) |
| `Invalidator` | `warning` | отсутствует или некорректен идентификатор агрегата (`broken_id`) |
| `Supervisor` | `info` | старт дерева, корень отключён, инвалидатор отключён подчинённым тумблером |
| подписка | `error` | сбой подписки подписчика инвалидатора |

- `:irrelevant_event` и обход кеша по точной версии не логируются.
- Недоступность кеша логом не отмечается: обращение идёт на каждый запрос, и `warning` заливал
  бы лог со скоростью RPS. Сигнал — исход `:cache_error` и алерт на него
  (`deps/core/docs/rules/21-observability.md`, «Рекомендованные алерты»).
- События и счётчики: `[:cache, :request]` → `requests_total{cache, result}`;
  `[:cache, :invalidation]` → `invalidations_total{cache, result}` с исходом `:invalidated`,
  `:cleared` или `:broken_id`. Исходы обращений — `:hit`, `:miss`, `:store_error`, `:cache_error`;
  `:expired` фасад не эмитит: Cachex не отличает истёкший ключ от отсутствующего.
- Прямой `invalidate/1` из usecase счётчик инвалидаций не трогает: его эмитит только инвалидатор.
- Провайдер размеров читает имена из `caches/0`; маркеры поколений тоже лежат в кеше, поэтому
  размер включает их — отдельного ETS нет. Недоступный кеш провайдер пропускает: гейдж уходит в
  stale, а не в ноль.

## Конфигурация

Кеш — тот случай, ради которого ключ конфигурации и остался: по конвенции `Config.repo!/1` дал
бы `.Pg`, поэтому подмену на `.Cached` объявляют явно (`13-repos.md`, «DI»).

```elixir
# config/config.exs — подмена реализации и опции кеша
config :project, Project.Domain.<BC>.<ReadModel>.ReadRepo,
  Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached

config :project, Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
  store: Project.Domain.<BC>.<ReadModel>.ReadRepo.Pg,
  ttl_ms: :timer.minutes(10)
```

- `store:` — модуль read-репозитория, `ttl_ms:` — положительное целое; дефолта у TTL нет. Читает
  `Core.Config.cache!/1` в рантайме, на каждом вызове фасада: подмена store и TTL не требует
  пересборки. Нарушение формы роняет старт дерева `ArgumentError`, а не первый запрос.
- Опции дерева — под ключом `config :project, Core.Cache.ReadRepo.Supervisor`: `enabled:`,
  `cache:` (модуль фасада), `name:`, `invalidator:` (`module:`, `enabled:`, `subscriber_name:`,
  `instance:`, `reader:`, `subscriber:`). Их собирает одна функция приложения и передаёт в
  `children/0` контекста; её же читают `watch_list/1`, `stream_readers/1` и `caches/0`
  (`17-otp-concurrency.md`, «Дерево кеша read-модели»).
- Тумблеры MUST лежать в `config/runtime.exs`: `enabled:` — корень дерева, `invalidator.enabled:`
  — подчинённый. В prod оба MUST быть включены: выключенный инвалидатор оставляет кеш на одном
  TTL, то есть отдаёт устаревшее значение до `ttl_ms`. Цену выключения `enabled:` пишет
  развёртывание — все чтения идут в store, как без кеша.
- `instance:` MUST задаваться окружением (`POD_NAME`, `HOSTNAME`), когда Erlang не распределён:
  без неё все ноды — `nonode@nohost` и делили бы один курсор (`17-otp-concurrency.md`).
- ReadRepo актора (`13-repos.md`, «Репозитории актора») даёт те же ключи со своим именем
  `Project.Domain.<BC>.<Aggregate>.<Actor>.ReadRepo`, а его кеш лежит в подкаталоге актора, под его
  ReadRepo.

```elixir
# config/runtime.exs — тумблеры дерева и идентичность экземпляра
config :project, Core.Cache.ReadRepo.Supervisor,
  enabled: System.get_env("CACHE_ENABLED", "true") == "true",
  cache: Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
  name: Project.Domain.<BC>.<ReadModel>.Cache,
  invalidator: [
    module: Project.Domain.<BC>.<ReadModel>.ReadRepo.Invalidator,
    enabled: System.get_env("CACHE_INVALIDATOR_ENABLED", "true") == "true",
    subscriber_name: "<read-model>-cache",
    instance: System.fetch_env!("POD_NAME"),
    reader: [connection: Project.Mq.Connection]
  ]
```

`config/test.exs` SHOULD возвращать репозиторий на `.Pg` и MUST выключать инвалидатор подчинённым
тумблером: кеш проверяется адресно, а не участвует в каждом тесте. Кеш-специфичный тест зовёт
`.Cached` напрямую, а доставку инвалидатору гонит `Core.Outbox.Test.drain/2` — тем же обработчиком,
что работает в проде (`19-testing.md`, «Кеш»). Дерево кеша при этом остаётся поднятым: без Cachex
тест получил бы `:cache_error` вместо проверки кеша.

## Перенос рукописного кеша

Новый кеш MUST идти через фасад библиотеки; рукописный `.Cached` SHOULD мигрировать при следующем
касании. Миграция механическая, по шагам из `CHANGELOG.md`:

1. Тело `<ReadRepo>.Cached` заменить на `use Core.Cache.ReadRepo, behaviour: <ReadRepo>`
   (с `scope:` — если был ACL-скоуп в ключе). Свои ключи, `Cachex.fetch`, разбор ошибок и
   эмиссию `requests_total` удалить.
2. Тело `<ReadRepo>.Invalidator` заменить на `use Core.Cache.Invalidator, cache: <Cached>,
   topics: [...]`; локальный список тегов и `<Aggregate>.Event.names()` удалить. У read-модели на
   проекции добавить топику `await: <Проекция>`.
3. `<ReadRepo>.Supervisor` удалить; в `children/0` контекста поставить
   `{Core.Cache.ReadRepo.Supervisor, cache_opts()}`, `watch_list/0` и `stream_readers/0` собрать
   его функциями, `caches/0` — из `cache/0` фасада.
4. Ключи `store:` и `ttl_ms:` оставить как были; тумблеры перенести в `config/runtime.exs`
   (корень и инвалидатор), `instance:` задать окружением.
5. Контрактный тест behaviour гонять на `.Pg` и `.Cached` (`19-testing.md`); проверку гонки и
   исключений store не дублировать — её держит библиотека.

## Связанные правила

- Read- и write-репозитории — `13-repos.md`
- Топики, подписчики и DLQ — `14-events-outbox.md`
- Дерево процессов и тумблеры — `17-otp-concurrency.md`
- Провайдер размеров и алерты — `21-observability.md`
- Алерты кеша — `deps/core/docs/rules/21-observability.md`
- Персональные данные — `23-personal-data.md`
- Контрактные тесты фасадов — `19-testing.md`
- Контракт фасада, инвалидатора и дерева — `deps/core/docs/adr/0109-reliable-read-model-cache.md`
