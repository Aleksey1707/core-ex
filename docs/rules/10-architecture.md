# Архитектура библиотеки

- **Область.** Границы библиотеки целиком: `Core.Config`, резолв зависимостей в макросах, адаптеры
  брокеров, `Core.Web.*`, `mix.exs`.
- **Читать перед.** Правкой конфигурации и её резолва, добавлением адаптера брокера или
  `optional`-зависимости, правкой границы HTTP; любой ссылкой из `lib/` на приложение-потребителя.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Что это

`:core` — библиотека, подключаемая git-зависимостью к нескольким разным приложениям.
Она даёт фундамент (`Prim`, `Codec`, `Repo`, `Es`, `Outbox`, `Mq`, `PubSub`, `Helper`,
`Web`, PromEx-плагины) в пространстве `Core.*`; домен, роутер с эндпоинтом и композиционный
корень остаются у потребителя. Раскладка `Project.*` —
`deps/core/docs/rules/app/10-architecture.md`,
«Top-level namespaces».

## Главный инвариант: библиотека не знает потребителя

`Core` MUST NOT содержать ссылок на конкретное приложение: ни на его модули, ни на его
имя OTP-приложения, ни на его конфигурационные ключи. Всё, что нужно от хоста, приходит
одним из пяти путей:

| Что | Как получает зависимость |
|---|---|
| Инфра-синглтоны (`dao`, `codec`, `tz`, `clock`, ключ шифрования, KEK хранилища ключей, реализации `Outbox.Repo` и `Es.Personal.KeyStore`) | `Core.Config` — `config :core, ...` |
| Реализации репозиториев и портов (доменных, `Outbox.Repo`, `Es.Personal.KeyStore`) | конвенция `<Behaviour>.Pg`; ключ конфигурации — только при подмене |
| OTP-процессы и деревья (`Outbox.Supervisor`, `Mq.Stream.*`, `PubSub.MqSubscriberReliable`) | `opts` от supervisor'а потребителя |
| Макросы (`Repo.Pg`, `Repo.Pg.Schema`, `Repo.Pg.StateStored`, `Es.Aggregate.Repo.Pg`, `Es.Outbox`, `Es.Projection`, `Prim.DateTime`, `Prim.Date`) | `use`-опция (`repo:`, `codec:`, `tz:`), без неё — `Core.Config` в рантайме |
| Кеш read-модели (`store:`, `ttl_ms:`) | `Core.Config.cache!/1` — app-env потребителя под модулем фасада `<ReadRepo>.Cached` |
| PromEx-плагины | списки процессов / размеров — MFA-провайдер в `opts` плагина |

**Контроль — линтер, а не компилятор** (компилятор границ здесь не применяется: приложение одно).
`scripts/boundary_lint.exs` (цель `make boundary-check`, первый шаг цепочки) разбирает
AST `lib/**/*.ex` и проверяет три правила:

| # | Правило | Почему |
|---|---|---|
| 1 | `Mix.Project` в `lib/` MUST NOT встречаться | сборочный контекст принадлежит потребителю |
| 2 | `Application.{get_env,fetch_env,fetch_env!,compile_env,compile_env!}` с **литеральным** именем приложения MUST называть только `:core` или `:argon2_elixir` | чужое имя в библиотеке не зашивается |
| 3 | `Core.Config.otp_app/0` MUST NOT вызываться вне `lib/core/config.ex` | имя потребителя приходит переменной, и правило 2 его не видит: единственный источник — `otp_app/0`, и звать его вправе только `Core.Config` |

Разбор идёт по AST, а не грепом: `Application.compile_env!` внутри `@moduledoc` — строковый
литерал, а не обращение. Чтение app-env по имени в **переменной** правилом 2 не ограничено
(`Mq.Stream.Credentials.from_env/2`): имя даёт вызывающий, библиотека его не знает.

Доступ к app-env потребителя по имени, известному самой библиотеке, живёт только
в `Core.Config` (`repo!/1`; `cache!/1` — модуль фасада кеша read-модели; ADR-0006, `DEBT.md`) —
правило 3 и есть машинная форма этого инварианта.

## Компиляция не имеет права требовать конфиг потребителя

Библиотека собирается как зависимость — раньше, чем загружается конфигурация приложения,
и всегда раньше `runtime.exs`. Поэтому:

- значения `Core.Config`, которые читает библиотечный код, резолвятся **в рантайме**, а не
  модульными атрибутами; исключение — `repo!/1` на call site потребителя
  (`Application.compile_env/3`, ADR-0006);
- макрос, которому нужен фасад или `Ecto.Repo`, при отсутствии явной опции подставляет
  **вызов** (`Core.Config.codec()` / `Core.Config.dao()`), а не запечённый модуль: резолв
  делает `Core.Helper.Opts.module_or_config!/4` (`Repo.Pg.Schema`, `Repo.Pg.StateStored`,
  `Es.Aggregate.Repo.Pg`, `Es.Outbox`, `Es.Projection`); `Repo.Pg` хранит `repo:` как есть и
  берёт DAO на каждом вызове — `Core.Repo.Pg.dao/1`;
- реализация outbox-репозитория — вызов `Core.Config.outbox_repo()` в момент записи
  (`Core.Es.Store.Write`, общий путь `Repo.Pg.StateStored` и `Es.Aggregate.Repo.Pg`), а не
  опция макроса;
- `tz` у `Prim.DateTime` / `Prim.Date` без опции `tz:` — вызов `Core.Config.tz()` в теле
  функции (`now/0`, `today/0`);
- реализация доменного времени — вызов `Core.Config.clock()` на каждый `Core.Clock.now/0`
  (`11-domain.md`, «Доменное время (`Core.Clock`)»);
- имена telemetry-событий строятся вызовом `Core.Telemetry.event/1`, а не атрибутом:
  префикс задаёт потребитель (`config :core, telemetry_prefix: [...]`).

Нарушение выглядит одинаково: `mix deps.compile core` падает с
`Core.Config: не задан config :core, ...` у любого потребителя.

Проверяется: `test/core/macro_config_test.exs` — компилирует макросы репозиториев, `Es.Outbox`
и `Es.Projection` со снятыми ключами `codec` и `dao`.

## Контракт конфигурации

```elixir
config :core,
  otp_app: :project,          # обязателен: app-env с DI-ключами потребителя; читает repo!/1 на компиляции call site
  dao: Project.Infra.DAO,      # обязателен
  codec: Project.Codec.Internal, # обязателен
  tz: "Etc/UTC",             # опционален, дефолт "Etc/UTC"
  telemetry_prefix: [:project], # опционален, дефолт [otp_app()]; префикс имён telemetry-событий
  clock: Core.Clock.System   # опционален, дефолт; в config/test.exs — Core.Clock.Test

config :core, Core.Security.Secret, secret_key: "<base64 fernet key>"

# только приложению с ПДн в событиях на встроенном хранилище ключей
config :core, Core.Es.Personal.KeyStore.Pg,
  keks: %{1 => "<base64 32 байт>"},
  current_kek: 1,
  index_secret: "<base64 32 байт>"

# кеш read-модели: app-env потребителя под модулем фасада, читает Core.Config.cache!/1
config :project, <ReadRepo>.Cached,
  store: <ReadRepo>.Pg,  # модуль read-репозитория
  ttl_ms: 300_000        # обязателен: положительное целое, без дефолта
```

Реализации репозиториев и порта хранилища ключей в контракт не входят: `Core.Config.repo!/1`,
`Core.Config.outbox_repo/0` и `Core.Config.key_store/0` выводят их из имени behaviour по
конвенции `<Behaviour>.Pg`, и ключ нужен только при подмене (`13-repos.md`, «DI»; ADR-0006;
`config :core, Core.Es.Personal.KeyStore, MyImpl` — ADR-0075). `key_store/0` резолвит реализацию
в рантайме, а конфигурацию встроенной реализации она читает при обращении: сборка KEK не требует.
Форму KEK и секрета индекса проверяет `Core.Es.Personal.KeyStore.Pg.ensure_configured!/0`
(`23-personal-data.md`, «KEK и секрет индекса»).

Конфигурацию кеша read-модели (`store:`, `ttl_ms:`) читает `Core.Config.cache!/1` из app-env
потребителя под модулем фасада `<ReadRepo>.Cached`; `ttl_ms` обязателен и без дефолта, форма
проверяется при каждом чтении. Это второй после `repo!/1` доступ к app-env по имени, известному
библиотеке; он остаётся внутри `Core.Config` (правило 3) и читается в рантайме, поэтому подмена
store и TTL не требует пересборки.

Полное описание, включая обязанности потребителя, — в `README.md`.
`Core.Config.validate!/0` проверяет контракт на старте приложения.

## Адаптеры и абстракции

Адаптеры брокеров (`Mq.Writer` / `Mq.ReaderReliable`: `Mq.Stream.*`, `Mq.Kafka.Writer`,
`Mq.Kafka.Reader`) и DLQ в Postgres (`Mq.Dlq.Writer` / `Mq.Dlq.Reader`) живут в библиотеке —
конкретный клиент/коннекшн или репозиторий приходит им аргументом или через `opts`.

Клиентские библиотеки объявлены `optional: true`, а модули, которым нужен клиент
на этапе компиляции (`use RabbitMQStream.Connection`, структура `%OsirisChunk{}`) или которые
зовут его напрямую (`:brod.produce_sync/5`: без клиента вызов — предупреждение компилятора, а
модуль — ложный сигнал «адаптер собран» для `ensure_available!/0`), обёрнуты в
`if Code.ensure_loaded?/1`. Потребитель платит только
за тот брокер, который использует. Правила при добавлении нового адаптера:

- всё, что не требует клиента на этапе компиляции, MUST оставаться вне условия
  (`Mq.Stream.Writer` работает с любым connection-модулем и компилируется всегда; DDL и запросы
  смещений `Mq.Kafka.Reader` — `Mq.Kafka.Migration` и `Mq.Kafka.Reader.Store`: миграция
  потребителя накатывается независимо от состава его `deps`);
- ссылки на условные модули из безусловных MUST попадать в
  `elixirc_options: [no_warn_undefined: [...]]` в `mix.exs`; там перечислены
  `Core.Cache.ReadRepo.Cachex`, `Core.Mq.Stream.Reader`, `Core.Mq.Kafka.Writer`,
  `Core.Mq.Kafka.Reader`;
- новый брокер подключается реализацией behaviour `Mq.Writer` / `Mq.ReaderReliable` —
  как в библиотеке, так и на стороне потребителя;
- у адаптера MUST быть `ensure_available!/0` на модуле брокера, делегирующая общей проверке
  `Core.Helper.OptionalClient.ensure_available!/1` строкой опций, а не копией `cond` (образцы —
  `Core.Mq.Stream`, `Core.Mq.Kafka`): отличает «клиента нет в deps» от «клиент есть, но `core`
  собран без него»;
- инвариант «библиотека собирается без клиентов» держится на сборке без них: собственные
  тесты библиотеки его не ловят, в них оба клиента есть всегда. Тот же приём —
  у `ecto_sql` (`if Code.ensure_loaded?(Postgrex) do` вокруг `Ecto.Adapters.Postgres.Connection`).

Кеш read-модели — тот же optional-клиент: `{:cachex, "~> 4.1", optional: true}`. Макрос
`use Core.Cache.ReadRepo` на Cachex при компиляции не ссылается; модуль, который зовёт Cachex
(`Core.Cache.ReadRepo.Cachex`), собран под `if Code.ensure_loaded?(Cachex)`, а стабильная точка
входа `Core.Cache.ReadRepo.Cache` собирается всегда и без клиента отдаёт
`{:error, :unavailable}`. Доступность проверяет `Core.Cache.ensure_available!/0` поверх
`Core.Helper.OptionalClient.ensure_available!/1` (`dep: :cachex`,
`requirement: "~> 4.1"`). Без клиента фасад компилируется и читает store мимо кеша с исходом
`:cache_error`.

Проверяется: `make compile-no-optional` (`mix compile --no-optional-deps
--warnings-as-errors`, часть `make`).

### Wire-формат принадлежит адаптеру

`Mq.Message` — внутренняя модель, а не контракт провода: `Mq.Writer` / `Mq.ReaderReliable`
задают порядок публикации и обработку ошибок, но не то, во что сообщение превращается
на проводе. Модель рассчитана на запись чужого топика — байтовый ключ, заголовки с любыми
именами, `nil`-тело у tombstone, позиция источника (ADR-0032), — и адаптер, чей провод выразить
её целиком не может, отказывает громко, а не искажает (`Mq.Stream.Codec` на tombstone и байтовом
ключе).

- представление MAY различаться между адаптерами (`Mq.Stream.Codec` — JSON с base64-телом,
  `Mq.Kafka.Writer` / `Mq.Kafka.Reader` — нативно, `Mq.Dlq.*` — колонками `bytea` таблицы
  `mq_dlq`);
- адаптер MUST документировать своё представление в `@moduledoc` и держать кодек в
  собственном пространстве имён (`Mq.Stream.Codec`, а не `Mq.Codec`): общее имя врёт о том,
  что формат один на всех;
- продюсер и потребитель одного топика MUST использовать один адаптер;
- адаптер MUST отбрасывать то, чью позицию в потоке он не может назвать, а не отдавать
  наверх с догадкой (чанк с sub-entry batching в `Mq.Stream.Reader` — `error` и
  `decode_drop` на весь чанк);
- unified wire-формат между брокерами — отдельная задача с dual-read на переходный период,
  а не побочный эффект правки адаптера.

Почему формат не унифицирован и чем платим — ADR-0004.

Сконфигурированные клиенты брокеров (например, клиент Kafka `:brod` под id приложения —
handle `Mq.Kafka.Writer` и `client:` у `Mq.Kafka.Reader`), их supervision, runtime-тумблеры и
реестры доменных процессов остаются в app-слое потребителя.

## Граница HTTP

`Core.Web.*` — то, что на границе HTTP одинаково у всех потребителей и **не** зависит
ни от Phoenix, ни от OpenApiSpex. Исключения — условные зависимости от OpenApiSpex (ADR-0064) и
Sentry (ADR-0071): то, что в таблице помечено «при `open_api_spex`» или «при `:sentry`», собирается,
только если зависимость есть у приложения («OpenAPI-схемы wire» и «Служба учёта ошибок» ниже):

| Модуль | Роль |
|---|---|
| `Core.Web.Params` | параметры запроса → значения (`find` / `get` / `get!`), `page/2`, `If-Match` → `Version`: `explicit_version/2` (только явная), `expected_version/2` (`*` → `:current`), `optional_version/2` (нет заголовка → `:current`) |
| `Core.Web.Prefer` | заголовок `Prefer` (RFC 7240) → предпочтения `respond-async` / `wait`, режим ответа при серверном пределе (`mode/2`) и значение `Preference-Applied` по итоговому статусу (`applied/3`) |
| `Core.Web.Response` | обёртка ответа `%{status: "ok", data}` / `%{status: "error", data, code, message}` (ADR-0062) и данные страницы `%{items, total}` |
| `Core.Web.ErrorMapper` | `%Error{}` → `{статус, обёртка ответа, уровень лога}` (`map/2`); обёртка 401 плага аутентификации (`unauthorized/1`); статус ошибки, не дошедшей до контроллера, → обёртка ответа (`by_status/2`); ошибки разбора запроса по OpenAPI → `{422, обёртка ответа, nil}` (`cast_errors/2`, только при `open_api_spex`) |
| `Core.Web.Response.Schema` | OpenAPI-схемы обёртки ответа, только при `open_api_spex` (ADR-0065): `success(data)` / `success()` / `page(item)` — анонимные схемы успеха и страницы со схемой данных аргументом, `error()` — `ErrorResponse`, одна схема на все статусы ошибки |
| `Core.Web.Params.Schema` | OpenAPI-описание параметров запроса, только при `open_api_spex`: `page(opts)` — query-параметры `limit` / `offset` с границами `Core.Pagination` и опциями `Core.Web.Params.page/2` |
| `Core.Web.CriticalError` | отчёт о критической ошибке в службу учёта ошибок и идентификатор ошибки для обёртки 500 (`report/2`), только при `:sentry` |
| `Core.Web.MetricsPlug` | standalone-сервер метрик поверх `PromEx.Plug` |
| `Core.Web.HealthPlug` | liveness (`/health`, `200` без проверок) и readiness (`/ready`, `SELECT 1` по каждому репозиторию из `:ecto_repos` приложения с пределом `timeout:`, `200` либо `503` с `warning` в лог) в эндпоинте приложения |
| `Core.Web.Event` | событие страницы событий на wire: `use` в модуле приложения порождает `to_wire/2` — событие и словарь ссылок → map для JSON, при `labels: true` — с названием и сведениями, `to_wire_page/2` — страница событий и контекст → `Core.Result` со страницей wire-элементов (словарь ссылок собирает сама функция), при `open_api_spex` — и схема этого JSON (ADR-0066; `11-domain.md`, «Wire сведений») |
| `Core.Web.Keys` | camelCase ↔ snake_case ключей (`camelize/1` / `snakify/1` — рекурсивно; `camelize_key/1` / `snakify_key/1` — один ключ) |

`Core.Web.*` возвращает **данные**: map обёртки и кортеж ответа. Ни `Plug.Conn`, ни
`Phoenix.Controller` в них не участвуют (исключения — `MetricsPlug` и `HealthPlug`, они и есть
плаги).

Что остаётся у потребителя (роутер, эндпоинт, контроллеры, `FallbackController`, схемы, плаги,
презентеры) — `deps/core/docs/rules/app/15-web-api.md`.

`Core.Web.ErrorMapper.map/2` — чистая функция: `{статус, обёртка ответа, уровень лога}`.
`Logger` зовёт потребитель по возвращённому уровню (`nil` — не логировать): так таблица остаётся
запросом и проверяется тестом построчно.

| Ошибка | Статус | `code` | `message` | Лог |
|---|---|---|---|---|
| `%Error{kind: :domain, code: :version_mismatch}` | 412 | `"<ns>/version_mismatch"` | `message` | — |
| `%Error{kind: :domain, code: :access_denied}` | 403 | `"<ns>/access_denied"` | `message` | — |
| `%Error{kind: :app, code: :deadline_exceeded}` | 503 | `"service_unavailable"` | константа | `:warning` |
| `%Error{code: c}` любого `kind`, `c` в `auth_codes:` | 401 | `"not_authorized"` | константа | `:debug` |
| `%Error{kind: :domain}` | 400 | `"<ns>/<code>"` ошибки | `message` | — |
| `%Error{kind: :app}` с любым `code` | 500 | `"internal_error"` | шаблон | `:error` |
| прочее (не `%Error{}`) | 500 | `"internal_error"` | шаблон | `:error` |

- Статус по `code:` разбирается только у `kind: :domain`: прикладную ошибку клиенту показывать
  нельзя, и она обязана попасть в лог (`12-errors.md`).
- Дедлайн команды — исключение из строки `kind: :app`: 503 с константным текстом, `message`
  ошибки наружу не уходит, уровень лога `:warning`; отчёт `Core.Web.CriticalError` не зовётся —
  перегрузка не критическая ошибка. `Retry-After` — опция потребителя, не требование библиотеки
  (`deps/core/docs/rules/app/15-web-api.md`, «Дедлайн команды»).
- Доменный `:not_found` — 400 по строке `kind: :domain`; своя строка 404 в
  `Core.Web.ErrorMapper.map/2` MUST NOT. `:not_found` домен отдаёт и на ресурс из URI, и на запись,
  на которую ссылается тело команды, а по `%Error{}` маппер их не различит: 404 на существующий
  ресурс клиент прочтёт как «ресурса нет». Отказу домена на команде с `If-Match` 404 не нужен —
  по RFC 9110 §13.2.1 ответу достаточно не быть ни 2xx, ни 412. Приложение, чей домен разводит
  коды «ресурс не найден» и «ссылка не найдена», MAY отдать 404 своей клозой `map/1` перед
  делегированием.
- На 401 наружу MUST уходить константные код и текст независимо от причины: разные коды и тексты
  позволяют перебирать учётки, сессии и токены. Причина — только в лог (`Error.format_chain/1`).
- Константы 401 одни на всех путях отказа: строка `map/2`, `by_status(401)` и плаг аутентификации
  собирают обёртку одной сборкой (`unauthorized/1` — вход для плага) — иначе один отказ уходит
  клиенту разными кодами (`"not_authorized"` и имя статуса `"unauthorized"`).
- Ошибку разбора запроса по OpenAPI (`render_error:` у `OpenApiSpex.Plug.CastAndValidate`) отдаёт
  `Core.Web.ErrorMapper.cast_errors/2`: 422, `code` — `"invalid_params"`, `message` — константа,
  нарушения — `data.errors` (`code` элемента — `reason` нарушения без `ns`, `message` — текст
  OpenApiSpex с путём поля). Неудавшаяся составная схема (`anyOf` / `oneOf`) даёт один элемент
  `"any_of"` / `"one_of"` на свой путь: нарушения её ветвей и названия схем наружу не уходят.
  Функция собирается только при `open_api_spex` (ADR-0068).
- Опции: `auth_codes:` (дефолт `~w(unauthorized auth_failed invalid_token session_not_found)a`),
  `unauthorized_message:` (`map/2`, `unauthorized/1`, `by_status/2`), `critical_message:`
  (`map/2`, `by_status/2`, `critical/1`), `error_id:` (`map/2`, `by_status/2`, `critical/1` —
  только статус 500), `invalid_params_message:` (`cast_errors/2`).
- Обёртку 500 MUST собирать `Core.Web.ErrorMapper.critical/1`: строки 500 `map/2` и
  `by_status(500)` зовут ту же сборку, а не `Response.error(:internal_error, …)`. С `error_id:`
  она несёт идентификатор ошибки из службы учёта ошибок дважды — `data.errorId` и вторым
  предложением `message` («<шаблон>. Идентификатор ошибки: <id>»); без него — прежний шаблон и
  пустой `data` (ADR-0071).
- Своя строка таблицы — клоза `map/1` маппера приложения. Свои клозы MUST объявляться **перед**
  делегированием в `Core.Web.ErrorMapper.map/2`: `map/2` не макрос и не behaviour, и порядок
  клоз — это приоритет строк.
- Состав множества ошибок (`Error.many`) — `12-errors.md`, «Состав на границе HTTP».
- `code` обёртки — пара `ns` и `code` доменной `%Error{}` строкой `"<ns>/<code>"`
  (`Core.Web.Response.error/1`), отдельного словаря кодов ответа нет: свой код ответа — код
  ошибки в каталоге `<Aggregate>.Errors` или своя клоза `map/1`
  (`{429, Core.Web.Response.error(err), :debug}`). Один `code` у разных `ns` — разные ошибки
  (`not_found` есть в каждом каталоге), и без `ns` клиент их не различит; новое поле обёртки под
  `ns` — MUST NOT, форма обёртки зафиксирована (ADR-0067).
- Доменную ошибку обёрткой MUST собирать `Core.Web.Response.error/1`; атомная форма
  `Response.error/2,3` — только для констант границы (`"internal_error"`, `"not_authorized"`,
  `"invalid_params"`, `"service_unavailable"`, имена статусов), они идут без `ns`.

Ошибку, не дошедшую до контроллера (`ErrorJSON` потребителя), раскладывает
`Core.Web.ErrorMapper.by_status/2` (ADR-0062):

| Статус | `code` | `message` |
|---|---|---|
| 401 | `"not_authorized"` | константа, как у `unauthorized/1` (`unauthorized_message:`) |
| 4xx из таблицы Plug | имя статуса (`Plug.Conn.Status.reason_atom/1`) | фраза статуса |
| 4xx вне таблицы Plug | `"bad_request"` | фраза 400 |
| 500 | `"internal_error"` | шаблон, как у `critical/1` (`critical_message:`, `error_id:`) |
| 5xx кроме 500 | `"internal_error"` | шаблон без идентификатора ошибки (`critical_message:`) |

- `code` на 4xx MUST быть именем статуса, а не `"internal_error"`: клиент читает его как сбой
  сервера и не различает 404, 413 и 415.
- Статус вне таблицы Plug MUST NOT ронять функцию: его отдаёт чужой плаг
  (`Plug.Exception.status/1`), и упавший рендер ответа на ошибку оставил бы клиента без обёртки.

Проверяется: `test/core/web/error_mapper_test.exs` — таблица построчно, `:not_found` → 400 отдельным
тестом, состав `Error.many` — describe «множество ошибок», `by_status/2` — describe «by_status/2 —
ошибка до контроллера», обёртка 500 и `error_id:` — describe «critical/1 — обёртка 500»; `code`
доменной ошибки — `test/core/web/response_test.exs`, describe «error/1 — доменная ошибка».

### OpenAPI-схемы wire

Схема того, что библиотека пишет в HTTP-ответ, живёт в библиотеке рядом с дампом, а
`open_api_spex` объявлен `optional: true`: описывать API через OpenAPI — выбор потребителя
(ADR-0064).

- Модуль библиотеки MUST NOT ссылаться на `OpenApiSpex` безусловно. Схема с параметром
  приложения — оболочки модулей схем в `quote` макроса, который включается, только если при
  раскрытии `use` `Code.ensure_loaded?(OpenApiSpex)`; тела схем строят функции условного модуля
  библиотеки, параметр — их аргумент, а `core`, собранный без `open_api_spex`, — `CompileError`
  в `use` с подсказкой пересборки (образец — `Core.Web.Event` и `Core.Web.Event.Schema`); модуль
  схемы без параметра — под `if Code.ensure_loaded?(OpenApiSpex)`, ссылки на него из безусловных —
  в `elixirc_options: [no_warn_undefined: [...]]`, как у адаптеров брокеров. Функция безусловного
  модуля, чей аргумент — тип `OpenApiSpex`, — под `if Code.ensure_loaded?(...)` внутри модуля
  вместе со своими атрибутами (образец — `Core.Web.ErrorMapper.cast_errors/2`).
- Схема и дамп с параметром приложения (профиль кодека, ссылка на учётную запись) MUST
  порождаться одним `use` в модуле потребителя, параметр — опцией этого `use`: он задан один раз и
  в схеме, и в дампе.
  Названия схем — от имени модуля потребителя, модули схем — в его пространстве.
- Схема данных места вызова (схема `data` эндпоинта) MUST приходить аргументом функции условного
  модуля библиотеки, а не опцией `use` и не модулем ответа у потребителя: с дампом она параметр не
  делит, и порождать в его пространстве нечего (ADR-0065, `Core.Web.Response.Schema`).
- Схемы библиотеки — порождённые и модули — MUST NOT строиться макросом `OpenApiSpex.schema/2`:
  он выключает предупреждения всего модуля, у потребителя — и храповик вывода типов порождённых
  функций (ADR-0014). Схема — `OpenApiSpex.build_schema/2` в атрибуте и `schema/0` под
  `@behaviour OpenApiSpex.Schema`.
- Тест библиотеки MUST сверять дамп каждой формы со схемой, порождённой тем же `use` или отданной
  условным модулем.

Проверяется: `make compile-no-optional` — сборка без `open_api_spex`; `make consumer-check` —
фикстура-потребитель без `open_api_spex` собирает модули с `use Core.Web.Event` без
предупреждений; сверка дампа со схемой — `test/core/web/event_test.exs`,
`test/core/web/event/details_test.exs`, `test/core/web/response/schema_test.exs`.

### Служба учёта ошибок

`:sentry` объявлен `optional: true` (`~> 14.0`): службу учёта ошибок подключает потребитель,
которому она нужна (ADR-0071).

- `Core.Web.CriticalError` — единственный модуль библиотеки, который зовёт SDK; он MUST оставаться
  под `if Code.ensure_loaded?(Sentry)`, ссылки на него из безусловных модулей MUST NOT.
- Обёртка 500 с идентификатором ошибки (`Core.Web.ErrorMapper`, опция `error_id:`) от `:sentry`
  MUST NOT зависеть: идентификатор приходит строкой.
- Конфигурацию SDK (DSN, окружение, релиз, LoggerHandler) библиотека MUST NOT задавать — она у
  потребителя.

Что пишет отчёт и когда его звать — `21-observability.md`, «Отчёт о критической ошибке».

Проверяется: `make compile-no-optional` — сборка без `:sentry`.

## Связанные правила

- Домен, `Prim`, `Codec` — `11-domain.md`
- Ошибки — `12-errors.md`
- Репозитории — `13-repos.md`
- События и outbox — `14-events-outbox.md`
- OTP — `17-otp-concurrency.md`
- Тесты — `19-testing.md`
- Соглашения по коду — `20-agreements.md`
- Метрики, трейсы, логи — `21-observability.md`
