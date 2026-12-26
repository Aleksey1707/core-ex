# 01: Публичный ReadRepo, отказ от Query и Resolver подписей

**What to build:** Правила чтения на `Core.*` переходят на публичный узкий `ReadRepo`: `WriteRepo` остаётся приватным, `Query` удаляется из архитектуры, один и тот же `ReadRepo` читают свои usecases и usecases другого контекста. Несколько `ReadRepo` по назначению разрешены, но `ReadRepo` не вызывает другой `ReadRepo`. Для подписей остаётся обычный модуль `Resolver` с `@behaviour Core.Labels.Resolver`, которому разрешено быть тонким фасадом над экспортированным `ReadRepo`; `Core.Labels` и `Core.Config` не меняются. Нормы, глоссарий и примеры документации библиотеки обновлены.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Публичный ReadRepo, Resolver без Query и отказ от Boundary](../spec.md) — «Публичный `ReadRepo` и удаление `Query`», «`Resolver` подписей»

- [x] Нормы app-яруса о чтении переписаны: `ReadRepo` — единственный контракт чтения read-модели; экспортируется, только когда его читает другой контекст; `Repo` всегда приватный; свои usecases читают `ReadRepo` напрямую, чужие — через экспортированный `ReadRepo` и `Core.Config.repo!/1`; роли и термина `Query` больше нет.
- [x] Упоминания `Query` как слоя чтения удалены или заменены в нормах архитектуры/usecases, репозиториев и read-модели, кеширования, проекций, событий/outbox, домена и подписей, тестирования, индексов и реестра placeholder'ов.
- [x] Зафиксированы несколько `ReadRepo` по назначению с именем по назначению и своим узким `View`; `ReadRepo` не вызывает и не делегирует другой `ReadRepo`; исключения `.Cached` (фасад без своих `Specs`), read-модели без таблицы, состояния на версии, ручных `ReadRepo` и вложенной read-only схемы своего контекста сохранены и перечислены явно.
- [x] Для экспортированного `ReadRepo` записано: нет декларации доступа и `check_access`; `View` не содержит полей, доступ к которым решает право пользователя; точки входа не ссылаются на `ReadRepo` — это норма ревью, автоматического `entry-read` нет; сам `ReadRepo` не является точкой входа.
- [x] Подписи: `resolver:` называет обычный модуль владельца с `@behaviour Core.Labels.Resolver`; резолвер может быть тонким фасадом над экспортированным `ReadRepo` и звать его через `Config.repo!(ReadRepo)`; он не входит в `exports`, не несёт проверку доступа, не вызывается точками входа, делает один вызов `ReadRepo` на пачку id и отвечает за правило `nil`/отсутствующего id; ограничение свежести/кеша из-за отсутствия `wait:` записано.
- [x] Документация и примеры `Core.Labels.ID` и `Core.Labels.Resolver` обновлены с `Query` на `Resolver`/`ReadRepo`; поведение `Core.Labels` и `Core.Config` не изменено, runtime-разрешение репозитория не добавлено.
- [x] Глоссарий и реестр имён обновлены: `Query` удалён, `ReadRepo` описан как публичный контракт чтения read-модели, при необходимости добавлены определения назначения и `Resolver`.
- [x] В затронутых темах не осталось противоречащих норм «чтение без проверки доступа — `Query`»; `make rules-check`, `make layout-check` и `make spec-check` зелёные.

## CHANGELOG

Для раздела «Ломающие изменения контракта» (вносит тикет 05):

- **Чтение read-модели — публичный `ReadRepo`; `Query` удалён.** `ReadRepo` — единственный контракт
  чтения read-модели: свои usecases читают его напрямую, другой контекст — экспортированный
  `ReadRepo` через `Core.Config.repo!(ReadRepo)` (литерал модуля), а доступ проверяет usecase
  вызывающего. `WriteRepo` (`Repo`) остаётся приватным всегда. Контекст экспортирует `ReadRepo`,
  только когда его читает другой контекст; экспортированный `ReadRepo` не несёт декларации доступа
  и `check_access`, его `View` не содержит полей, доступ к которым решает право пользователя, а
  точки входа на `ReadRepo` не ссылаются (норма ревью, автоматической проверки `entry-read` нет).
  У read-модели MAY быть несколько `ReadRepo` по назначению — `<ReadModel>.<Purpose>.ReadRepo` с
  узким `<ReadModel>.<Purpose>.View` в подкаталоге `<purpose>/`; `ReadRepo` MUST NOT вызывать или
  делегировать чтение другому `ReadRepo`. Исключения сохранены: `.Cached` (фасад без своих `Specs` и
  схемы), read-модель без таблицы, состояние на версии (`Core.Es.Aggregate.ReadRepo`/`.Pg` и ручной
  `ReadRepo`), вложенная read-only схема своего контекста. Причина: `Query` дублировал `ReadRepo` и
  заставлял оборачивать единственный контракт чтения ради другого контекста. Нормы —
  `docs/rules/app/10-architecture.md`, «Usecases»; `docs/rules/app/13-repos.md`, «Read-модель»;
  `docs/rules/22-projections.md`, «Read-after-write»; `CONTEXT.md`, «ReadRepo». Правка потребителя:
  - было: `Project.Domain.<BC>.<Aggregate>.Query` / `<ReadModel>.Query` — отдельный слой чтения без
    проверки доступа (или обёртка над приватным `ReadRepo`), в `exports` только `Query`;
  - стало: `Project.Domain.<BC>.<ReadModel>.ReadRepo` — единственный контракт чтения, экспортируется
    в `exports`, если его читает другой контекст; вызывающий usecase резолвит его
    `@read_repo Core.Config.repo!(ReadRepo)` (с `require Core.Config`); свои usecases зовут
    `ReadRepo` напрямую; когда доступ решает право пользователя — зовётся экспортированный usecase;
    `Query` удалить, вызовы перевести на `ReadRepo`/usecase; при нескольких назначениях завести
    `ReadRepo` по назначению со своим узким `View`, не делегируя между `ReadRepo`.

- **Резолвер подписей — обычный модуль с `@behaviour Core.Labels.Resolver`, а не `Query`.** `resolver:`
  у `Core.Labels.ID` называет `<Aggregate>.Resolver` или `<ReadModel>.Resolver` (при нескольких —
  имя по назначению); `Core.Labels` и `Core.Config` не меняются, runtime-разрешение `ReadRepo` в
  библиотеку не добавлено. Резолвер MAY быть тонким фасадом над экспортированным `ReadRepo`:
  берёт его через `Core.Config.repo!(ReadRepo)` и делегирует `get_names/2` (или отображает узкий
  `View` в `Core.Labels.Refs.t()`), делает один запрос `ReadRepo` на пачку `ids`, отвечает за правило
  `nil`/отсутствующего id, не входит в `exports`, не несёт проверку доступа и не вызывается точками
  входа. У `get_names/2` нет `wait:` — свежесть и кеш определяются контрактом `ReadRepo` и самого
  резолвера. Причина: `resolver:` не умеет получать реализацию через `Core.Config.repo!/1`, и
  behaviour `ReadRepo` в нём падал бы. Нормы — `docs/rules/app/11-domain.md`, «Резолвер подписей»;
  `docs/rules/app/13-repos.md`, «Страница потока»; `lib/core/labels/id.ex`,
  `lib/core/labels/resolver.ex`. Правка потребителя:
  - было: `use Core.Labels.ID, ..., resolver: Project.Domain.Sales.Account.Query`;
  - стало: `resolver: Project.Domain.Sales.Account.Resolver`, где `Resolver` — обычный модуль с
    `@behaviour Core.Labels.Resolver`; тонкий фасад:
    `alias Project.Domain.Sales.Account.ReadRepo`, `require Core.Config`,
    `@read_repo Core.Config.repo!(ReadRepo)`,
    `def get_names(ids, context), do: @read_repo.get_names(ids, context)`.

## Comments

- Переписаны нормы чтения app-яруса (`ReadRepo` — единственный контракт чтения, публичный только
  при чтении другим контекстом, `WriteRepo` приватный, несколько `ReadRepo` по назначению со своим
  `View`, запрет `ReadRepo` → `ReadRepo`, исключения и `Resolver` подписей), удалены упоминания
  `Query` как слоя чтения из свода, глоссария, реестра имён и примеров `Core.Labels.ID`/`Resolver`;
  `Core.Labels` и `Core.Config` не изменялись. Раздел `Boundary` сохранён для тикета 03.
- Проверки: `elixir scripts/rules_lint.exs`, `layout_lint.exs`, `spec_lint.exs` — без нарушений;
  `mix compile --warnings-as-errors` — успешно; `MIX_TEST_PARTITION=1 mix test test/core/labels` —
  258 passed; `mix format --check-formatted lib/core/labels/id.ex lib/core/labels/resolver.ex` — ок.
- Коммит один, в ветке `ticket/01-public-read-repo-query-resolver`; заметки для следующих тикетов —
  `.scratch/public-read-repo-no-boundary/notes/01.md`.
