# Модуль живёт в namespace владельца контракта

Модуль библиотеки называется по подсистеме, чей контракт он реализует, а `Core.Helper` остаётся
местом общих helper'ов без внешних библиотек. По этому правилу `Core.Helper.{Transact, AfterCommit,
Savepoint, Lock}` переезжают в `Core.DAO.*`, `Core.Helper.Keys` — в `Core.Web.Keys`, а
`Core.Mq.Client` — в `Core.Helper.OptionalClient`: проверка не знает MQ и обслуживает любой
optional-клиент. Норму держит линтер `helper-purity` (`scripts/boundary_lint.exs`).

## Контекст

- `CONTEXT.md`, «Хранение»: `Repo` — контракт доступа к агрегату, «знает домен и `Version`, не знает
  SQL»; `DAO` — единственный `Ecto.Repo`, который заводит у потребителя, и оперирует «соединением и
  транзакцией». Все четыре DB-хелпера принимают `Ecto.Repo.t()`, то есть DAO.
- `Core.DAO` (`lib/core/dao.ex`) уже builder `Ecto.Repo` потребителя и вставляет
  `AfterCommit.wrap` в `transact` / `transaction`: транзакционная обвязка принадлежит тому же
  namespace.
- `Core.Repo` — builder behaviour репозитория агрегата, `Core.Repo.Pg` — его реализация на Postgres:
  advisory-lock и SAVEPOINT к контракту агрегата не относятся.
- `Core.Transact` (аннотация `@transact`) и `Core.Es.Transact` (транзакция команды с повтором) —
  отдельные механизмы; их имена и места не меняются.
- `Core.Helper.Keys` — преобразование camelCase ↔ snake_case для границы HTTP; `Core.Web.*` — то,
  что на этой границе одинаково у всех потребителей (`10-architecture.md`, «Граница HTTP»).
- `Core.Mq.Client` назван по подсистеме, но её не знает: `ensure_available!/1` принимает модули
  клиента и адаптера опциями и одинаково проверяет `:rabbitmq_stream`, `:brod` и `:cachex`.
- `Core.Helper.Lock` в `lib/` не вызывается (только комментарий в
  `lib/core/es/projection/checkpoint.ex`) — это потребительский API стартовой инициализации
  (`docs/rules/app/10-architecture.md`).
- Прецеденты: аксессоры ключей контекста переехали к владельцу ключа (ADR-0111), wire-формат живёт
  у адаптера, а не в общем `Mq.Codec` (`10-architecture.md`, «Wire-формат принадлежит адаптеру»).

## Рассмотренные варианты

### Оставить хелперы в `Core.Helper`

`Core.Helper` продолжает собирать всё, что «не домен»: транзакции, блокировки, HTTP-ключи,
optional-клиенты. Отклонено: имя перестаёт что-либо значить, а чистоту namespace нельзя проверить —
в нём уже лежит зависимость от `Ecto`.

### `Core.Repo.*` или `Core.Repo.Pg.Lock`

Транзакции и блокировки выглядят частью работы с репозиторием. Отклонено: `Core.Repo` — контракт
агрегата, `Core.Repo.Pg` — его реализация, а хелперы оперируют `Ecto.Repo` потребителя и SQL.
`CONTEXT.md` прямо разводит `Repo` и `DAO`; `docs/rules/app/13-repos.md` — тоже.

### `Core.Helper.Dependency`

Имя называет механизм, а не предмет. Отклонено: в своде механизм уже называется
«optional-клиент» (`10-architecture.md`, «Адаптеры и абстракции»), и `Dependency` разошёлся бы с
ним.

### `@deprecated`-делегаты на один выпуск

В Elixir депрекация есть у функций, а не у модулей: пришлось бы держать делегаты каждого вызова.
API 0.x, замена — поиск-замена, как в ADR-0111. Отклонено: ренейм жёсткий.

### Без линтера

Общее правило владения без инвентаря модулей не проверить, но чистоту `Core.Helper` — можно:
запрет внешних библиотек не перечисляет наши модули и не устаревает с каждым переездом. Отклонено:
норма без проверки размоется (тот же довод, что в ADR-0111).

### `Core.DAO.{Transact, AfterCommit, Savepoint, Lock}` (принято)

Хелперы — обвязка `Ecto.Repo` потребителя: транзакция, savepoint, advisory-lock, after-commit.
`DAO` — термин `CONTEXT.md` для этого репозитория, а `Core.DAO` уже существует.

### `Core.Web.Keys` (принято)

Ключи camelCase ↔ snake_case нужны только на границе HTTP, и `Core.Web.*` — её namespace.
`Core.Helper.Map.stringify_keys/1` не меняется: это операция над map, а не формат границы.

### `Core.Helper.OptionalClient` (принято)

`OptionalClient` называет предмет проверки и не притворяется частью MQ; `Core.Helper` — место
общего механизма без внешней библиотеки.

## Решение

- `Core.Helper.{Transact, AfterCommit, Savepoint, Lock}` → `Core.DAO.{Transact, AfterCommit,
  Savepoint, Lock}`, файлы — в `lib/core/dao/`. Переезд жёсткий, без `@deprecated`-делегатов.
- `Core.Helper.Keys` → `Core.Web.Keys`, файл — `lib/core/web/keys.ex`.
- `Core.Mq.Client` → `Core.Helper.OptionalClient`, файл — `lib/core/helper/optional_client.ex`;
  `@moduledoc` называет не только брокеры, но и `:cachex`.
- Норма — `docs/rules/20-agreements.md`, «Владение модулем»: модуль живёт в namespace подсистемы,
  чей контракт он реализует; `Core.Helper` — helper'ы без внешних библиотек (`Ecto.*`, `Plug.*`,
  `Phoenix.*`, клиенты брокеров, `Cachex`). Ссылки на норму — ADR-0111 и «Wire-формат принадлежит
  адаптеру».
- Новое правило `helper-purity` в `scripts/boundary_lint.exs`, только режим библиотеки и только
  `lib/core/helper/**`: запрет ссылок на внешние библиотеки из запретного списка. Тесты правила —
  в `test/scripts/boundary_lint_test.exs`.
- CHANGELOG — «Ломающие изменения контракта», финальный выпуск 0.19.0; `CONTEXT.md` не меняется:
  термины `DAO`, `Repo` и граница HTTP уже определены.

## Последствия

- Потребитель меняет вызовы: `Core.Helper.Transact.run/3` → `Core.DAO.Transact.run/3`,
  `Core.Helper.AfterCommit.register/1` → `Core.DAO.AfterCommit.register/1` и так же остальные;
  `Core.Helper.Keys.camelize/2` → `Core.Web.Keys.camelize/2`; прямой вызов
  `Core.Mq.Client.ensure_available!/1` → `Core.Helper.OptionalClient.ensure_available!/1`.
  Стабильные точки входа `Core.Mq.Stream.ensure_available!/0`, `Core.Mq.Kafka.ensure_available!/0` и
  `Core.Cache.ensure_available!/0` не меняются.
- Алиас листа работает как раньше: `alias Core.DAO.Transact` не конфликтует с
  `alias Project.Infra.DAO`; алиас родителя `alias Core.DAO` в таких файлах не используется.
- `make boundary-check` держит чистоту `Core.Helper` детерминированно; новый helper в этом
  namespace с зависимостью от `Ecto` падает на линтере, а не на ревью.
- Цена: ломающий ренейм публичного API и правка документации; данные, wire-формат и `es_events` не
  мигрируют.
