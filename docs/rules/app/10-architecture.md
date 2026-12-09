# Архитектура приложения

- **Область.** `lib/**`, `config/**`: namespaces, раскладка файлов, границы `boundary`, акторы,
  usecases, DI, композиционный корень, конфигурация библиотеки.
- **Читать перед.** Новым BC, актором, usecase или модулем; переносом модулей между слоями;
  правкой DI, дерева `boundary` и конфигурации `:core`.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Границы самой библиотеки, контракт `Core.Config`, адаптеры брокеров и состав `Core.Web.*`
нормирует `deps/core/docs/rules/10-architecture.md`. Здесь — то, что обязано быть сделано
**на стороне приложения**.

## Top-level namespaces

Потребитель — один Mix-проект с одним `otp_app` и одним `DAO`; umbrella не поддерживается.
`otp_app:` списком у `Core.Es.Event.TagsCase` — частный случай ратчета, а не заявка на
поддержку.

| Namespace | Path | Назначение |
|---|---|---|
| `Core` | зависимость `:core` | shared-фундамент: `Prim`, `Enum`, `Codec`, `View`, `Context`, `Error`, `Es`, `Repo`, `Outbox`, `Mq`, `PubSub`, `Web`, `Helper` |
| `ProjectApp` | `lib/project_app.ex`, `lib/project_app/` | композиционный корень — одна граница: список контекстов, дерево процессов, очередь, метрики, настройка трассировки (сэмплер `ProjectApp.Otel.Sampler`), задачи релиза и mix-таски (см. «Корень и сток») |
| `Project.Codec` | `lib/project/codec.ex`, `lib/project/codec/` | граница кодека: Prim-профили `Project.Codec.Prim.{Internal,External}`, entity-фасады `Project.Codec.{Internal,External}`, реестр плагинов (см. «Boundary») |
| `Project.Domain.<BC>` | `lib/project/domain/<bc>.ex`, `lib/project/domain/<bc>/` | bounded context — граница верхнего уровня: оглавление — корень границы, каталоги агрегатов и уровня контекста (см. «Раскладка», «Boundary») |
| `Project.Infra` | `lib/project/infra.ex`, `lib/project/infra/` | граница-сток без зависимостей на домен: `DAO`, `StreamID`, Ecto-типы схем (`Project.Infra.Types.<Type>`) (см. «Корень и сток») |
| `Project.Authz` | `lib/project/authz.ex`, `lib/project/authz/` | порт проверки доступа: behaviour, макрос декларации, каталог ошибок отказа, заглушка (см. «Проверка доступа») |
| `Project.ContextFactory` | `lib/project/context_factory.ex` | фабрика контекста: сборка `%Context{}` единицы работы, включая плаг контекста web (`11-domain.md`, «Context») |
| `ProjectWeb` | `lib/project_web/` | HTTP-поверхности, плаги, презентеры |
| `ProjectIngest` | `lib/project_ingest.ex`, `lib/project_ingest/` | граница входа внешней системы (MAY): подписчики её брокера, разбор её формата, DLQ; зовёт usecases контекстов (см. «Boundary») |
| `ProjectTest` | `test/support/` | обвязка тестов: case-модули `ProjectTest.DataCase`, `ProjectTest.ConnCase`, дублёры (`19-testing.md`); заготовка `test/project_test.exs` от `mix new` удаляется — имя занято границей |

Модуль верхнего уровня, не попавший в таблицу, — либо подсистема приложения `Project.<Subsystem>`
со своей границей (см. «Раскладка»): аутентификация `Project.Auth`, клиент внешнего сервиса, — либо
признак того, что слой выбран неверно. Таблица закрыта: новый вид модуля верхнего уровня в неё не
добавляется.

### Корень и сток

Корень `ProjectApp` держит то, что собирает приложение целиком и не принадлежит ни одному
контексту. Граница у него одна: дерево процессов, метрики и очередь ссылаются друг на друга, а
единственная граница, которой видны и контексты, и web, — корень.

| Модуль | Путь | Назначение |
|---|---|---|
| `ProjectApp` | `lib/project_app.ex` | корень границы: `use Boundary`, список объявлений контекстов `contexts/0` (`17-otp-concurrency.md`, «Объявления контекста») |
| `ProjectApp.Application` | `lib/project_app/application.ex` | проверки конфигурации на старте, дерево процессов, включая процессы Core, и сборка объявлений контекстов |
| `ProjectApp.PromEx` | `lib/project_app/prom_ex.ex`, `lib/project_app/prom_ex/` | плагины метрик и MFA-провайдеры списков |
| `ProjectApp.MetricsServer` | `lib/project_app/metrics_server.ex` | сервер метрик вне `Endpoint` (`21-observability.md`) |
| `ProjectApp.Release` | `lib/project_app/release.ex`, `lib/project_app/release/` | задачи релиза без Mix: миграции через `bin/project eval`; задачи оператора, общие для mix-таски и `bin/` |
| `Mix.Tasks.*` | `lib/mix/tasks/` | mix-таски приложения (см. «Boundary» и «Раскладка») |

Сток `Project.Infra` держит инфраструктуру, которой домен не нужен: от него зависят контексты,
подсистемы и корень, а сам он не зависит ни от кого.

| Модуль | Путь | Назначение |
|---|---|---|
| `Project.Infra.DAO` | `lib/project/infra/dao.ex` | единственный `Ecto.Repo` |
| `Project.Infra.StreamID` | `lib/project/infra/stream_id.ex` | namespace UUIDv5 идентификаторов из ключа (`13-repos.md`) |

### Задачи релиза

Mix в релизе нет: миграции и команды оператора над таблицами библиотеки зовутся через
`bin/project eval` из `ProjectApp.Release`. Библиотека даёт задачи готовыми, и `ProjectApp.Release`
MUST делегировать им, а не собирать свой обход `Ecto.Migrator` или свой `UPDATE`: состав
репозиториев, статус и захват записи — контракт библиотеки.

| Задача библиотеки | Что делает | Приложение загружает |
|---|---|---|
| `Core.Release.migrate(:project)` | накатывает невыполненные миграции каждого репозитория из `:ecto_repos` | сама |
| `Core.Release.rollback(:project, repo, version)` | откатывает миграции репозитория до `version` включительно | сама |
| `Core.Outbox.Release.requeue(:all \| ids)` | возвращает `:failed` записи outbox в очередь (`14-events-outbox.md`, «Runbook: записи в `:failed`») | вызывающий — `Application.load(:project)` |
| `Core.Outbox.Release.republish_since(:project, since)` | переопубликует события окна из хранилища событий в outbox (`14-events-outbox.md`, «Runbook: восстановление базы») | сама |
| `Core.Mq.Dlq.Release.requeue(repo, target)` | возвращает записи DLQ в обработку (`14-events-outbox.md`, «DLQ в Postgres») | вызывающий — `Application.load(:project)` |

Задача приложение не стартует: на время команды поднимается только репозиторий, и она работает
рядом с запущенным сервером. Ответ оператору — число записей или миграций, печатает его сама задача.

```elixir
defmodule ProjectApp.Release do
  @app :project

  def migrate, do: Core.Release.migrate(@app)

  def rollback(version), do: Core.Release.rollback(@app, Project.Infra.DAO, version)

  def outbox_requeue(target) do
    Application.load(@app)
    Core.Outbox.Release.requeue(target)
  end

  def outbox_republish_since(since), do: Core.Outbox.Release.republish_since(@app, since)
end
```

```bash
bin/project eval 'ProjectApp.Release.migrate()'
bin/project eval 'ProjectApp.Release.rollback(20260902110000)'
bin/project eval 'ProjectApp.Release.outbox_requeue(:all)'
bin/project eval 'ProjectApp.Release.outbox_republish_since(~U[2026-10-19 09:00:00Z])'
```

## Раскладка

Путь файла от `lib/` MUST совпадать с именем модуля в snake_case:
`Project.Domain.<BC>.<Aggregate>.Repo` лежит в `lib/project/domain/<bc>/<aggregate>/repo.ex`. Имя
модуля — ключ поиска: файл находится по нему без обхода дерева, а модуль не по пути не найдёт ни
читатель, ни агент.

- Сверяется `Macro.underscore` имени модуля, а не обратное преобразование пути: аббревиатура
  `Project.HTTPClient` лежит в `lib/project/http_client.ex`.
- Верхнеуровневый модуль в файле MUST быть один. Вложенный `defmodule` следует за родителем и
  своего файла не требует — кроме события и команды: вложенные в семейство
  `<Aggregate>.Event` / `<Aggregate>.Cmd`, они MUST лежать каждое в своём файле (`13-repos.md`,
  «Событие и команда»). Одноимённые определения в ветках `if` — один модуль.
- Mix-таска MUST лежать по конвенции Mix — по имени задачи, а не по имени модуля:
  `Mix.Tasks.Foo.Bar` (задача `mix foo.bar`) — в `lib/mix/tasks/foo.bar.ex`.
- Раскладка `test/` — `19-testing.md`, «Раскладка `test/`».

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `module-path`.

### Состав контекста

Bounded context `Project.Domain.<BC>` MUST раскладываться вертикалью по агрегату: всё об агрегате —
в его каталоге `<bc>/<aggregate>/`, а то, что не принадлежит одному агрегату, — в каталогах
уровня контекста по виду содержимого. Общая часть `<BC>.Common` и срезы инициаторов на уровне
контекста — MUST NOT: они разносят агрегат, его чтение и его usecases по разным деревьям, и правка
одного понятия идёт через все.

```text
lib/project/domain/<bc>.ex                  # оглавление — корень границы контекста
lib/project/domain/<bc>/
  <aggregate>.ex                           # агрегат
  <aggregate>/
    cmd.ex, cmd/<name>.ex                  # команды
    event.ex, event/<name>.ex              # события, кодек семейства — event/codec.ex
    errors.ex, outbox.ex                   # каталог ошибок, outbox-маппинг
    repo.ex, repo/pg.ex                    # репозиторий записи
    projection.ex, read_repo.ex, view.ex   # read-модель агрегата
    <name>.ex                              # воркер задачи, которую исполняет usecase агрегата
    <component>/                           # реакция, которая зовёт usecases агрегата
    usecases.ex                            # общее чтение нескольких акторов
    query.ex                               # чтение без проверки доступа: для usecases, не для входа
    <actor>/usecases.ex                    # usecases актора
    <actor>/repo.ex, <actor>/read_repo.ex  # свой ACL-фильтр актора
    <actor>/view.ex                        # своя форма данных актора
  values/<value>.ex                        # значение без агрегата-владельца
  <concept>/                               # понятие контекста: модель нескольких агрегатов
  errors.ex                                # ошибки нескольких агрегатов
  authz.ex                                 # реализация порта проверки доступа — у контекста прав
  <read_model>/                            # read-модель не по агрегату — каталог по назначению
  <operation>/<actor>/usecases.ex          # операция над равноправными агрегатами
  reactions/<component>/                   # реакция, которая зовёт usecases нескольких агрегатов
  supervision.ex                           # объявления для корня: проекции, процессы, дети
```

- Актор — инициатор операций: роль пользователя или системный процесс (фоновые задачи, импорт,
  подписчики брокера). Его usecases над агрегатом — модуль `<Aggregate>.<Actor>.Usecases` в
  подкаталоге актора; чтение, общее нескольким акторам, — `<Aggregate>.Usecases`. Имя актора
  свободно: `Admin`, `Client`, `System`. Актор MAY не совпадать с типом учётной записи: это роль
  в контексте.
- Имя актора MUST NOT совпадать с именем типа в каталоге того же агрегата: `<Aggregate>.<Actor>`
  стал бы и подкаталогом актора, и модулем типа. Переименовывается тип — актор (`System`)
  встречается у многих агрегатов, тип — у одного. Исключение — тип, который и есть учётная запись,
  от имени которой действует актор (`User.System` рядом с `User.System.Usecases`): понятие одно,
  и вложенные модули типа MAY лежать в каталоге актора. Агрегат, названный как его контекст
  (`<BC>.<BC>.*`), — допустим: повтор убирает `alias` на месте вызова.
- Свои репозитории и View актора MAY лежать в его подкаталоге, только когда у актора свой
  ACL-фильтр или своя форма данных: таблица, проекция, схема и запись остаются общими
  (`13-repos.md`, «Репозитории актора»). В остальных случаях акторы читают и пишут общие модули
  каталога агрегата.
- Usecases актора, которые зовут не из web, а из воркеров, подписчиков и mix-тасок, MUST получать
  актора от `ContextFactory` (`11-domain.md`), а не собирать контекст на месте. Исключение —
  граница аксессора текущего пользователя (`11-domain.md`, «Context»).
- Значение без агрегата-владельца MUST лежать в `values/` — `Project.Domain.<BC>.Values.<Value>`,
  ошибки нескольких агрегатов — в `<BC>.Errors`, read-модель не по агрегату — каталогом по
  назначению рядом с агрегатами, реакция, которая зовёт usecases нескольких агрегатов, — в
  `reactions/`. Реакция и воркер одного агрегата лежат в его каталоге (`17-otp-concurrency.md`,
  «Место компонента», «Фоновые задания»).
- Модель, общая нескольким агрегатам контекста и не сводимая к одному значению (правила и
  шаблоны расчёта с их реестром, кодеками и ошибками), MUST лежать каталогом по понятию
  `<bc>/<concept>/` — `Project.Domain.<BC>.<Concept>.*`: в `values/` она не помещается, а под одним
  из агрегатов читалась бы его частью. Usecases, проекции и репозитория в нём нет — появились, и
  это агрегат или read-модель по назначению. Имя понятия MUST NOT занимать имя модуля, который
  нужен рядом: `Process` затеняет модуль Elixir и читается как процесс агрегата
  `<Aggregate>.Process` (`deps/core/docs/rules/20-agreements.md`, «Алиасы модулей»; ADR-0049).
- Часть приложения без агрегатов (хранилище файлов, интеграция с внешним сервисом) MUST быть
  подсистемой `Project.<Subsystem>` вне `Domain` — своей границей (см. «Boundary»), а не
  контекстом: контекст без агрегатов — граница без модели. Агрегат в подсистеме MUST NOT: появился
  агрегат — это bounded context. Порт подсистемой не является: контекстов он не видит, а работу
  делает его реализация (см. «Проверка доступа»).
- Техническое состояние без версии и событий (сессии, журнал прогонов, слот взаимоисключения) —
  не агрегат: оно лежит в подсистеме, его хранилище, кеш и чистка — один компонент
  (`17-otp-concurrency.md`, «Место компонента»), репозиторий —
  `Project.<Subsystem>.<Name>.Repo{,.Pg}` с резолвом через `Core.Config.repo!/1`.
- Тип, который вводит модель контекста и который его агрегат хранит в состоянии (пространство
  имён у разрешений), MUST лежать в каталоге этого агрегата, а общий нескольким агрегатам — в
  `values/`: это часть модели, и вынос в подсистему разрезал бы её ссылками в обе стороны. Билдер,
  который модель сама подключает (`use` в агрегатах контекста), — часть модели и лежит в контексте;
  реестр адаптеров одного контекста (каналы доставки уведомлений) MAY остаться в нём. Адаптер,
  которому нужны данные другого контекста, остаётся в контексте и берёт их через `exports`
  владельца, а его сетевой транспорт (HTTP-клиент внешнего сервиса) — подсистема, которая
  контекстов не читает и получает данные аргументами: подсистема, которая читает контекст и
  которую контекст зовёт, — цикл границ.
- Механизм над моделью, который зовут usecases контекстов (проверка доступа), MUST быть портом с
  реализацией в контексте модели, а не подсистемой: контекст модели сам зовёт механизм, и
  подсистема, которая читает модель, замкнула бы с ним цикл границ, а тест usecase через неё
  готовил бы данные чужой модели (см. «Проверка доступа»).
- Собственный тип подсистемы (ключ объекта хранилища файлов) остаётся в подсистеме, даже если его
  хранит агрегат: ссылка контекста на подсистему разрешена, и связь односторонняя. Значение,
  общее нескольким контекстам, лежит в контексте, который его вводит; остальные видят его через
  `exports` этого контекста (`11-domain.md`, «Prim и Enum»).
- Ключ, который агрегат не читает ни в состоянии, ни в решениях (`decide` / `evolve`), а называют
  только декларации механизма в usecases (пространство разрешений), MUST объявлять контекст в своём
  оглавлении — не агрегат (`<Aggregate>.ns/0`) и не реестр механизма: новый агрегат не правит
  центральный реестр, а порт не знает контекстов. Декларация называет ключ атомом, макрос порта
  сверяет его при компиляции (см. «Проверка доступа»).
- Отступление от признака типа модели — строка `DEBT.md`
  (`deps/core/docs/adr/0025-model-types-in-common.md`). Ссылку контекста на реализацию порта и
  необъявленный ключ ловит сборка (см. «Проверка доступа»).

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `bc-root`: часть
`<BC>.Common` и срез — namespace `<BC>.<X>.Usecases` с модулями usecases внутри, который сам модулем
не объявлен. Нарушение одно на часть и ставится на её первый модуль по пути. Остаток среза без
модулей usecases (actor-репозиторий `<BC>.<Actor>.<Aggregate>.ReadRepo`, воркер среза) от каталога
агрегата по имени не отличить, и правило его не видит.

### Модуль-оглавление

У каждого контекста MUST быть модуль-оглавление `Project.Domain.<BC>` в
`lib/project/domain/<bc>.ex` —
корень его границы: `use Boundary` с `deps` и `exports` (см. «Boundary») и объявления контекста,
которые читают на компиляции, — плагины кодека (`11-domain.md`, «Фасады и реестр плагинов») и
ключи пространств разрешений (см. «Проверка доступа»). Проекции, процессы агрегатов и детей для
корня приложения объявляет не оглавление, а `<BC>.Supervision` (`17-otp-concurrency.md`,
«Объявления контекста»). Без оглавления контекст не граница, а его состав читается только по
дереву каталогов. Оглавление лежит на уровне `domain/`,
рядом с каталогом контекста, а не внутри него.

`@moduledoc` оглавления SHOULD давать карту контекста: назначение, агрегаты, акторы, read-модели,
компоненты, ссылки на другие контексты.

```elixir
defmodule Project.Domain.Orders do
  @moduledoc """
  Заказы: оформление, оплата и отгрузка заказа клиента.

  - Агрегаты: `Order` (event-sourced), `Cart`.
  - Акторы: `Client` — оформление и отмена; `Admin` — ручная отгрузка; `System` — отмена
    неоплаченных по таймеру.
  - Read-модели: карточка заказа — в каталоге `Order`, очередь отгрузки `Backlog` — по назначению.
  - Компоненты: реакция на оплату счёта `Order.Payments`. Фоновые задачи: отмена `Order.Expiry`.
  - Другие контексты: цены и счета — `Project.Domain.Billing`, через его `exports`.
  """

  use Boundary,
    deps: [Project.Authz, Project.Codec, Project.ContextFactory, Project.Infra, Project.Domain.Billing],
    exports: [
      Order.Client.Usecases,
      Order.Admin.Usecases,
      Order.View,
      Order.ID,
      {Order.Event, []},
      Order.Outbox,
      Cart.Client.Usecases,
      Cart.ID,
      Supervision
    ]

  alias Project.Domain.Orders.Order

  @doc "Плагины кодека контекста; склеивает их `Project.Codec.plugins/0`."
  @spec codec_plugins() :: [module()]

  def codec_plugins, do: [Order.Event.Codec, Order.View.Codec]

  @doc "Пространства разрешений: описание и операции; склеивает их `ProjectApp.authz_namespaces/0`."
  @spec authz_namespaces() :: [{atom(), {String.t(), [atom()]}}]

  def authz_namespaces, do: [orders: {"Заказы и корзины клиентов", ~w(read create update)a}]
end
```

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `bc-index`: каталог
`lib/project/domain/<bc>/` без модуля `Project.Domain.<BC>` или оглавление без `use Boundary`; опции
границы и содержание `@moduledoc` не проверяются.

### Направления зависимостей

- Контекст, подсистема и точки входа MUST ссылаться на контекст только через его `exports` (см.
  «Boundary»): агрегат, репозиторий и read-модель контекста — его внутреннее устройство. Ссылка на
  модуль вне `exports` — предупреждение `boundary`, в пайплайне — ошибка сборки.
- Цикл между контекстами MUST NOT: взаимные ссылки — признак одной модели, и `boundary` ловит цикл
  сборкой. Цикл, который сейчас не развязать, MAY оформляться `dirty_xrefs` на одной стороне и
  строкой `DEBT.md` с причиной и условием снятия: склеить контексты или развернуть зависимость —
  решение карты контекстов. Ненужный `dirty_xrefs` `boundary` репортит сам, и исключение не
  переживает свою причину (`deps/core/docs/adr/0037-vertical-layout-context-boundary.md`).
- Внутри контекста направлений нет: каталоги агрегатов, акторов и уровня контекста — одна
  граница. Место операции над несколькими агрегатами — «Usecases».
- Контекст MAY звать подсистему `Project.<Subsystem>`, объявив её в `deps`: связь остаётся
  односторонней.
- Проверку доступа контекст MUST звать через порт `Project.Authz`, а не через контекст, который её
  реализует: в `deps` — порт, а не контекст прав (см. «Проверка доступа»).
- Сборка приложения и точки входа — закрытый состав границ: корень `ProjectApp` (дерево процессов,
  метрики, mix-таски, задачи релиза), `Project.Codec` (реестр плагинов), `ProjectWeb` и граница
  входа внешней системы `ProjectIngest` (MAY, см. «Boundary»). Точки входа — `ProjectWeb`,
  `ProjectIngest` и
  корень — зовут модули usecases контекстов, а на `Query` MUST NOT ссылаться: в нём нет проверки
  доступа («Usecases»); прочая граница вне контекстов видит контекст, как подсистема.
- Задача оператора, общая для mix-таски и `bin/` (стартовая инициализация, наполнение стенда),
  MUST лежать в `ProjectApp.Release.<Name>`, а не модулем верхнего уровня: модуль вне корня —
  подсистема, а не точка входа.

```elixir
# плохо — чужой контекст читает репозиторий контекста мимо его exports
defmodule Project.Domain.Orders.Order.Client.Usecases do
  alias Project.Domain.Billing.Invoice.ReadRepo
  require Core.Config
  @read_repo Core.Config.repo!(ReadRepo)
  def checkout(id, context), do: @read_repo.get(id, context)
end

# хорошо — через экспортированный модуль usecases
defmodule Project.Domain.Orders.Order.Client.Usecases do
  def checkout(id, context), do: Project.Domain.Billing.Invoice.Usecases.get(id, context)
end
```

Проверяется: `mix compile --warnings-as-errors` — нарушения `boundary` (см. «Boundary»); ссылку
точки входа на `Query` — `deps/core/scripts/boundary_lint.exs --consumer`, правило `entry-query`.

### Отступление

Отступление MUST быть записано строкой в `DEBT.md` приложения и отмечено маркером в блоке
комментариев прямо над `defmodule`. Маркер называет правило и строку `DEBT.md`:

```elixir
# boundary-lint: allow module-path — DEBT.md, «Файл не по имени модуля»
defmodule Project.Domain.<BC>.<Aggregate>.Repo do
```

- Маркер гасит нарушения только своего правила и только в строках своего модуля: нарушение DI
  (`13-repos.md`) в том же модуле ловится по-прежнему. Исключения — `bc-index` и `bc-root`:
  нарушение `bc-index` принадлежит каталогу контекста, и его гасит маркер над любым `defmodule` в
  оглавлении и в файлах `lib/project/domain/<bc>/`; нарушение `bc-root` принадлежит части —
  `Common` или срезу, — и его гасит маркер над любым её модулем.
- Маркер без ссылки на раздел `DEBT.md` (`DEBT.md, «<раздел>»`) не гасит ничего; хвостовой
  комментарий строки кода маркером не считается.
- Список исключений в конфигурации линтера MUST NOT: он расходится с кодом, а маркер виден на
  ревью рядом с отступлением (`deps/core/docs/adr/0023-consumer-layout-enforced.md`).

| Правило маркера | Что проверяет |
|---|---|
| `module-path` | путь файла = имя модуля, один верхнеуровневый модуль в файле, конвенция Mix, событие и команда не вложены в семейство |
| `bc-index` | каталог контекста без модуля-оглавления, оглавление без `use Boundary` |
| `bc-root` | `Common` или срез на уровне контекста — раскладка до вертикали |
| `projection-layout` | проекция не ровно `<BC>.<ReadModel>.Projection`, отдельный модуль записи `*.Projector` под `ReadRepo` (`13-repos.md`, «Проекции read-модели») |
| `web-root` | модуль в корне `ProjectWeb` вне таблицы и не поверхность (`15-web-api.md`, «Раскладка») |
| `entry-query` | точка входа (`ProjectWeb`, `ProjectIngest`, `ProjectApp`, `Mix.Tasks`) ссылается на `Project.Domain.**.Query` («Usecases») |

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` (шаг `boundary-check`,
`20-agreements.md`) — правила таблицы, только `lib/`.

## Обязательства перед библиотекой

Всё, что библиотека требует от приложения, лежит под её собственным ключом `config :core`. Ключи,
их обязательность и дефолты — `deps/core/docs/rules/10-architecture.md`, «Контракт конфигурации».

- `Project.Infra.DAO` MUST объявляться через `use Core.DAO`, а не `use Ecto.Repo`: иначе
  after-commit
  хуки (wake поллера outbox, эталон `Repo.Sc`) молча не выполняются, и ошибка проявится
  отложенной доставкой и перезаписью дочерних строк, а не падением.
- Состав реестра плагинов фасада, включая `Core.Outbox.Codec`, — `11-domain.md`, «Фасады и
  реестр плагинов».
- `otp_app` MUST лежать в `config.exs`: его читает `Core.Config.repo!/1` на компиляции каждого
  call site, и в `runtime.exs` он опоздает.
- `telemetry_prefix` MUST задаваться явно, даже когда совпадает с дефолтом `[otp_app()]`: он
  входит в имена telemetry-событий Core, и обработчики приложения, подписанные на них литералом
  имени, обязаны пережить смену `otp_app`. Имена метрик от него не зависят — их префикс задаёт
  `otp_app` модуля `use PromEx` (`PromEx.metric_prefix/2`) (`21-observability.md`).
- Клиент используемого брокера MUST быть объявлен в `deps` приложения: в библиотеке он
  `optional: true`, и без записи в `deps` адаптеров `Core.Mq.*` просто нет. После добавления или
  удаления клиента — `mix deps.compile core --force`, иначе адаптер останется в том состоянии, в
  каком его собрали.
- Ключи под `:project` — только подмена конвенции `<Behaviour>.Pg` (`13-repos.md`), выбор
  реализации порта (см. «Проверка доступа») и настройки подсистем самого приложения.
- Ключ `config :core, Core.Security.Secret` и проверка `Core.Security.Secret.ensure_configured!/0` —
  только приложению, использующему `Core.Security.Secret`: приложение без него секрет не
  настраивает и проверку не зовёт.

Старт MUST проверять конфигурацию до подъёма дерева — неверная конфигурация роняет старт, а не
всплывает на первом запросе (`17-otp-concurrency.md`):

```elixir
Core.Config.validate!()
# только приложению, использующему `Core.Security.Secret`:
Core.Security.Secret.ensure_configured!()
```

- Проверка адаптера MUST стоять на каждый используемый адаптер брокера и только на него:
  `Core.Mq.Stream.ensure_available!/0`, `Core.Mq.Kafka.ensure_available!/0`.
- Проверки старта компонента в `start/2` MUST NOT — они живут в его корне
  (`17-otp-concurrency.md`, «Компонент»); проверки очереди делает её дерево
  `Core.Outbox.Supervisor` (`14-events-outbox.md`, «Единственность поллера»).

## Файлы `config/`

Место значения задаёт момент, когда его читают: на компиляции, на старте релиза или только в
тестах.

| Файл | Что в нём |
|---|---|
| `config.exs` | `compile_env` и DI-подмены: `config :core` (`otp_app`, `telemetry_prefix`), подмена `<Behaviour>.Pg` (`13-repos.md`, «DI»), `.Cached` и TTL кеша (`16-caching.md`, «Конфигурация»), реализация и реестр порта `Project.Authz` (см. «Проверка доступа»), автостарт `oban_met` (`21-observability.md`, «Oban Web») |
| `runtime.exs` | env и тумблеры: `OUTBOX_*` (`14-events-outbox.md`, «Конфигурация»), тумблеры поддеревьев и опции процессов, `ES_PROJECTIONS_*` (`17-otp-concurrency.md`), тумблер инвалидатора кеша (`16-caching.md`) |
| `test.exs` | тестовый overlay: очередь выключена (`14-events-outbox.md`), кеш на `.Pg` (`16-caching.md`), тестовый plug HTTP-клиентов (`19-testing.md`, «Внешние зависимости»), мок порта `Project.Authz` (`19-testing.md`, «Проверка доступа»), служебные эндпоинты и PromEx выключены (`21-observability.md`, «Служебный эндпоинт», «Сервер метрик») |
| `dev.exs`, `prod.exs` | настройки окружения без секретов и env: уровень логов, `debug_errors`, `force_ssl` |

Секреты площадок и чтение env в `dev.exs` / `prod.exs` MUST NOT, их место — `runtime.exs`:
`prod.exs` исполняется на сборке, и значение запекается в релиз — секрет попадает в артефакт, а env
берётся с машины сборки, а не с площадки; env в `dev.exs` — второй источник рядом с
`runtime.exs`, и они разойдутся. Локальные учётные данные разработки (пароль базы в контейнере)
секретом площадки не являются.

```elixir
# плохо — config/prod.exs: значение машины сборки, секрет в артефакте
config :project, Project.Infra.DAO, password: System.fetch_env!("DB_PASSWORD")

# хорошо — config/runtime.exs
if config_env() == :prod do
  config :project, Project.Infra.DAO, password: System.fetch_env!("DB_PASSWORD")
end
```

## Boundary

Каждый модуль `lib/` MUST принадлежать границе `boundary`: модуль вне границ Boundary репортит
предупреждением, и в пайплайне это ошибка сборки.

| Boundary | `deps:` | Что внутри |
|---|---|---|
| `Project.Domain.<BC>` | контексты, от которых зависит, `Project.Codec`, `Project.Infra`, `Project.Authz`, подсистемы | bounded context: корень — оглавление, состав `exports` — ниже |
| `Project.Codec` | — (`check: [out: false]`) | Prim-профили, entity-фасады, реестр плагинов |
| `Project.Infra` | `[]` | сток без зависимостей на домен: `DAO`, `StreamID` |
| `Project.Authz` | `[]`; `exports: [Errors]` | порт проверки доступа: behaviour, макрос декларации, каталог ошибок отказа, заглушка |
| `Project.ContextFactory` | владельцы ключей контекста: граница аксессора текущего пользователя — контекст учётной записи или `Project.Auth` | фабрика контекста: сборка `%Context{}` единицы работы |
| `Project.<Subsystem>` | контексты, которые она читает, `Project.Infra` | подсистема приложения |
| `ProjectWeb` | контексты, `Project.Codec`, `Project.ContextFactory`; `check: [aliases: true]` | web-слой |
| `ProjectIngest` | контексты, подсистемы, `Project.ContextFactory`; `check: [aliases: true]` | граница входа внешней системы: подписчики её брокера, разбор её формата, DLQ |
| `ProjectApp` | контексты, подсистемы, `Project.Infra`, `Project.Authz`, `ProjectWeb`, `ProjectIngest` | композиционный корень: `Application`, список контекстов, `PromEx`, `MetricsServer`, `Release`, mix-таски |
| `ProjectTest` | — (`check: [in: false, out: false]`) | обвязка тестов `test/support/` |

- Bounded context MUST быть границей верхнего уровня, а `Project` границей не является
  (`deps/core/docs/adr/0037-vertical-layout-context-boundary.md`).
- `exports` контекста — модули usecases (`<Aggregate>.<Actor>.Usecases`, `<Aggregate>.Usecases`,
  `<ReadModel>.<Actor>.Usecases`, `<Operation>.<Actor>.Usecases`), модули `Query`, которые читают
  другие контексты (`<Aggregate>.Query`, `<ReadModel>.Query`, «Usecases»), View, типы ID, значения и
  аксессор текущего пользователя, которые видят другие границы (`11-domain.md`, «Prim и Enum»,
  «Context»), каталог ошибок контекста (`12-errors.md`), модули событий и их семейства, модули
  outbox с топиком производителя (`14-events-outbox.md`, «Топики и запись в очередь»), плагины
  кодека, модуль объявлений `Supervision` (`17-otp-concurrency.md`, «Объявления контекста»), модули
  воркеров, которых ставят другие контексты (`17-otp-concurrency.md`, «Фоновые задания»), модули
  telemetry компонентов, на чьи события подписаны плагины PromEx корня (`21-observability.md`,
  «Метрики»); агрегат, репозиторий, схемы, проекция и ReadRepo в него не входят. Семейство событий
  MAY экспортироваться целиком — `{<Aggregate>.Event, []}`: члены, нагрузки и кодек семейства.
- `Project.Codec` MUST нести `check: [out: false]`: фасад знает плагины всех контекстов, контексты
  зовут фасад, и без него это цикл границ. Контексты объявляют `deps: [Project.Codec]`, кодек —
  ни одного.
- `Project.Infra` — сток: от него зависят контексты, подсистемы и корень, а `ProjectWeb` и
  `ProjectIngest` держать его в `deps` MUST NOT.
- `Project.Authz` — порт: от него зависят контексты и корень, а сам он MUST NOT держать в `deps` ни
  одного контекста — реализацию называет конфигурация, а не ссылка (см. «Проверка доступа»).
  Экспорт порта — каталог отказа `Errors`: ошибку строит реализация в контексте прав.
- `Project.ContextFactory` — подсистема; запрет границе аксессора зависеть от неё —
  `11-domain.md`, «Context».
- `ProjectWeb` и `ProjectIngest` MUST нести `check: [aliases: true]`: без этой опции `boundary`
  видит
  вызов `DAO.all/1`, но не модуль, переданный значением (`Transact.run(DAO, …)`), и точка входа
  дотягивается до `DAO` мимо сборки.
- Граница входа `ProjectIngest` MAY — она есть у приложения, которое принимает сообщения внешней
  системы: компоненты подписчиков её брокера, разбор её формата и DLQ отклонённого
  (`17-otp-concurrency.md`, «Место компонента»). Её `deps` MUST быть только контексты и
  подсистемы (владелец соединения с брокером, фабрика контекста): чужой формат разбирает сам
  вход, а не профили кодека приложения. Репозиторий деревьев библиотеки (`repo:` у
  `Core.Mq.Dlq.Writer`, `Core.Mq.Dlq.Reader`, `Core.Mq.Kafka.Reader`) приходит опцией компонента
  из `config/runtime.exs`, как `repo:` у `Oban`: литерал `Project.Infra.DAO` во входе — ссылка на
  сток.
- Ошибки разбора формата внешней системы MUST лежать в каталоге входа `ProjectIngest.Errors`, а не в
  каталогах агрегатов контекста: неразбираемую запись агрегат не видел, и её исход —
  `{:reject, error}` в DLQ входа. Ошибки контекста вход получает только результатом его usecase
  (`12-errors.md`, «Словарь `ns`»).

  ```elixir
  # плохо — вход строит ошибку каталогом агрегата: агрегат эту запись не видел
  {:reject,
   Project.Domain.Orders.Order.Errors.domain(__MODULE__, :invalid_record, %{offset: offset})}

  # хорошо — каталог входа; ошибку контекста вход получает результатом его usecase
  {:reject, ProjectIngest.Errors.domain(__MODULE__, :invalid_record, %{offset: offset})}
  ```
- `Core.*` в `deps:` MUST NOT перечисляться: `boundary` размечает модули этого приложения, а
  чужое OTP-приложение его проверками не покрыто.
- Корень `ProjectApp` — единственная граница, которая сводит контексты и web вместе (старт
  `Endpoint`, PromEx-плагин Phoenix с `endpoint:` / `router:`). Зависеть от корня MUST NOT ни
  одной границе, контекстам и стоку ссылаться на `ProjectWeb` и `ProjectIngest` — тоже.
- Mix-таски лежат вне дерева `ProjectApp.*` — им нужен явный
  `use Boundary, classify_to: ProjectApp`.
- Обвязка `test/support/` без своей границы по имени MUST лежать в границе `ProjectTest` с
  `check: [in: false, out: false]`: `boundary` относит модуль к границе по префиксу имени, и
  case-модуль под `Project` или `ProjectWeb` оказался бы вне границ или в границе web со всеми её
  запретами.
- Цикл между контекстами и его оформление `dirty_xrefs` — «Направления зависимостей».

Ссылку web на `*Repo` и `DAO` ловит сборка: репозитории не входят в `exports` контекстов,
`Project.Infra` нет в `deps` web, а `check: [aliases: true]` видит и модуль, переданный значением.
Архитектурный тест на это не нужен — он был бы вторым механизмом на одно нарушение.
`Core.Repo.Sc` — shadow copy контекста, а не репозиторий, и библиотеку `boundary` не проверяет.

Проверяется: `mix compile --warnings-as-errors` — предупреждения `boundary` (`20-agreements.md`,
«Пайплайн проверок»).

## Проверка доступа

Проверка доступа — порт `Project.Authz`: behaviour проверки и макрос декларации, граница без `deps`
на контексты. Реализует порт контекст, который владеет моделью прав (роли, выданные разрешения), а
у приложения без такой модели — заглушка порта; реализацию выбирает композиционный корень. Ключи
пространств разрешений объявляет каждый контекст, корень склеивает их в реестр для реализации
(`deps/core/docs/adr/0042-authz-port.md`).

- Порт MUST держать behaviour `check/4` (типы учётной записи, ключ пространства, операции,
  `%Context{}`), макрос декларации и каталог ошибок отказа `Project.Authz.Errors`. У приложения без
  модели прав реализация — заглушка порта `Project.Authz.Stub`: контекст без агрегатов MUST NOT
  («Состав контекста»), а проверка, которой нужна модель, — уже реализация в контексте.
- Реализация в контексте прав — `Project.Domain.<BC>.Authz` в `lib/project/domain/<bc>/authz.ex` с
  `@behaviour Project.Authz`: модель она читает своими ReadRepo (`13-repos.md`, «Read-модель»). В
  `exports` реализация не входит — её называет только конфигурация.
- Декларация MUST стоять на каждом модуле usecases, который проверяет доступ, — модуле актора и
  модуле общего чтения `<Aggregate>.Usecases` («Usecases»): `use Project.Authz` с типом учётной
  записи `account:` и ключом пространства `namespace:`, общими для всех его usecases. Декларация
  импортирует макрос `check_user/2`, и usecase называет им операцию первым шагом, до транзакции
  («Usecases»).
- Модуль `Query` декларации MUST NOT нести: его зовут usecases, которые доступ уже проверили, —
  свои или другого контекста. Своя проверка в нём отказала бы вызывающему без права на чужое
  пространство (оформление заказа проверяет, что учётная запись клиента не заблокирована), а у
  реализации порта, которая читает `Query` другого контекста, замкнула бы рекурсию через порт
  (`deps/core/docs/adr/0053-query-for-other-contexts-without-declaration.md`).
- `account:` модуля общего чтения — список типов учётной записи акторов, чьё чтение он держит:
  реализация пропускает пользователя любого из них. Модуль актора MAY тоже назвать список, если
  роль в контексте держат учётные записи нескольких типов. Порт передаёт реализации список всегда.
- Usecase, которому кроме пространства модуля нужно второе (файлы заказа в пространстве файлов),
  называет его ключом `check_user/3`: дополнительные ключи MUST перечисляться опцией `namespaces:`
  декларации, и макрос сверяет ключ со списком декларации — ключ вне него даёт `CompileError` в
  строке вызова. Ключ пространства другого контекста в декларации MUST NOT: доступ к его данным
  проверяет его экспортированный usecase, а сверка ключа идёт по оглавлению своего контекста.
- Пространства своих агрегатов — описание и операции — MUST объявляться в оглавлении контекста
  функцией `authz_namespaces/0` (см. «Модуль-оглавление»). Декларация называет ключи своего
  контекста, и макрос сверяет их с `authz_namespaces/0` оглавления: ключ, которого контекст не
  объявил, — `CompileError`. Оглавление MUST читать тело модуля декларации — сверка ключей и атрибут
  пространств, по которому сверяет `check_user`; звать оглавление в теле макроса MUST NOT: только
  чтение телом модуля пересобирает модули деклараций при правке оглавления (ADR-0042, ADR-0054).
- Операции в `check_user` MUST быть литералом (`~w(update)a`) и объявлены в пространстве: макрос
  сверяет их с пространствами оглавления, и необъявленная или нелитеральные операции —
  `CompileError` в строке вызова. Порт сверяет операции ещё раз с реестром корня до вызова
  реализации: реестр называет MFA конфигурации, и его расхождение с оглавлениями — `ArgumentError`,
  ошибка программиста (ADR-0054).
- Реестр MUST склеивать одна функция корня `ProjectApp.authz_namespaces/0` из оглавлений
  контекстов; ключ, объявленный двумя контекстами, — `CompileError` склейки. Реализация получает
  реестр функцией порта `Project.Authz.namespaces/0`, которая зовёт MFA корня из конфигурации: от
  корня не зависит ни одна граница («Boundary»). Каталог ролей (роль — набор пространств и
  операций) — модель контекста прав, а не порта: она лежит в его агрегатах и значениях и берёт
  пространства и операции из `namespaces/0` (ADR-0046).
- Реализацию и реестр MUST называть ключ `config :project, Project.Authz` в `config.exs` — `impl:` и
  `namespaces:`, мок порта — `config/test.exs` (`19-testing.md`, «Проверка доступа»). Порт MUST
  читать ключ в рантайме, а не `compile_env`: литерал реализации в порте — ссылка на контекст
  прав, которую репортит `boundary` (ADR-0042).
- `ProjectApp.Application.start/2` MUST звать `Project.Authz.validate!/0` до подъёма дерева: ключ
  читается в рантайме, и опечатку в `impl:` иначе нашёл бы первый запрос (`17-otp-concurrency.md`,
  «Дерево процессов»).
- Отказ MUST быть ошибкой каталога `Project.Authz.Errors`, которую `ErrorMapper` понимает без своей
  клозы (`12-errors.md`, «Границы»): нет права — `%Error{kind: :domain, code: :access_denied}`,
  403; учётной записи нет или она заблокирована — `%Error{kind: :domain, code: :unauthorized}`,
  401 по `auth_codes:`. Существование пользователя плаг не проверяет (`15-web-api.md`,
  «Аутентификация в плагах»), и отличить «кто ты» от «тебе нельзя» может только реализация порта.

```elixir
# плохо — контекст зовёт реализацию: Orders зависит от модели прав, тест usecase готовит её данные
use Boundary, deps: [Project.Codec, Project.Infra, Project.Domain.Rights]

with :ok <- Project.Domain.Rights.Authz.check(:client, :orders, ~w(update)a, context),
  do: ...

# хорошо — lib/project/domain/orders/order/client/usecases.ex: тип учётной записи и пространство —
# у актора, операция — у usecase; ключи :orders и :order_files объявлены в authz_namespaces/0
use Project.Authz,
  account: :client,
  namespace: :orders,
  namespaces: [:order_files]

def cancel(%Order.ID{} = id, %Version{} = version, %Context{} = context, opts \\ []) do
  with :ok <- check_user(~w(update)a, context), ...
end

def attach(%Order.ID{} = id, file, %Context{} = context) do
  with :ok <- check_user(~w(update)a, context),
       :ok <- check_user(:order_files, ~w(create)a, context), ...
end

# хорошо — lib/project/domain/orders/order/usecases.ex: общее чтение двух акторов
use Project.Authz,
  account: [:client, :admin],
  namespace: :orders
```

```elixir
# lib/project/authz.ex — ключи и операции сверяет сборка, реализацию берёт конфигурация в рантайме
@required ~w(account namespace)a
@optional ~w(namespaces)a

defmacro __using__(opts) do
  :ok = Opts.validate!(opts, @required, @optional, "Project.Authz")
  accounts = opts |> Keyword.fetch!(:account) |> List.wrap()
  namespace = Opts.atom!(opts, :namespace, "Project.Authz")
  namespaces = [namespace | Keyword.get(opts, :namespaces, [])]
  # оглавление Project.Domain.<BC> — по имени модуля декларации (путь = имя модуля, «Раскладка»)
  index = index_of(__CALLER__.module)

  quote do
    @authz_namespaces unquote(index).authz_namespaces()
    @authz_declaration {unquote(accounts), unquote(namespace), unquote(namespaces)}
    Project.Authz.declared!(@authz_namespaces, unquote(namespaces), __MODULE__)
    import Project.Authz, only: [check_user: 2, check_user: 3]
  end
end

@doc "Проверить доступ реализацией, которую называет конфигурация; операции — из реестра."
@spec check([atom()], atom(), [atom()], Context.t()) :: Result.unit()

def check(accounts, namespace, ops, %Context{} = context) do
  :ok = declared_ops!(namespace, ops)
  impl().check(accounts, namespace, ops, context)
end

@doc "Проверить доступ к пространству модуля; операции — литерал, сверяется при сборке."

defmacro check_user(ops, context) do
  {_accounts, namespace, _namespaces} = Module.get_attribute(__CALLER__.module, :authz_declaration)
  check_call(namespace, ops, context, __CALLER__)
end

@doc "Проверить доступ к пространству из `namespaces:` декларации; ключ и операции — при сборке."

defmacro check_user(namespace, ops, context), do: check_call(namespace, ops, context, __CALLER__)

# ---

# раскрывается только сигил: `@ops` и переменная остаются AST и не проходят сверку литерала;
# ключ вне декларации, необъявленная или нелитеральные операции — CompileError в строке вызова
defp check_call(namespace, ops, context, caller) do
  {accounts, _namespace, namespaces} = Module.get_attribute(caller.module, :authz_declaration)
  ops =
    if match?({:sigil_w, _, _}, ops),
      do: Macro.expand(ops, caller),
      else: ops
  authz_namespaces = Module.get_attribute(caller.module, :authz_namespaces)
  :ok = compiled_ops!(authz_namespaces, namespaces, namespace, ops, caller)
  quote do: Project.Authz.check(unquote(accounts), unquote(namespace), unquote(ops), unquote(context))
end

defp impl, do: :project |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:impl)

# config/config.exs — реализацию выбирает корень
config :project, Project.Authz,
  impl: Project.Domain.Rights.Authz,
  namespaces: {ProjectApp, :authz_namespaces, []}

# lib/project_app.ex — реестр из оглавлений: ключ → {описание, операции}; дубль ключа — CompileError
@authz_namespaces Project.Authz.registry!(
                    Project.Domain.Billing.authz_namespaces() ++
                      Project.Domain.Orders.authz_namespaces()
                  )

def authz_namespaces, do: @authz_namespaces
```

Проверяется: `mix compile --warnings-as-errors` — ссылка контекста на реализацию и литерал
реализации в порте — предупреждения `boundary`; необъявленный и дублированный ключ, ключ
`check_user/3` вне декларации, необъявленная и нелитеральные операции — `CompileError` макроса
порта, его тест — фикстурой контекста (`19-testing.md`, «Проверка доступа»); расхождение реестра
корня с оглавлениями — `ArgumentError` порта.

## Usecases

Модуль usecases MUST называться `Project.Domain.<BC>.<Aggregate>.<Actor>.Usecases` и лежать в
подкаталоге актора `<bc>/<aggregate>/<actor>/usecases.ex`: usecases одного актора над одним
агрегатом — функции этого модуля. Чтение, общее нескольким акторам, — модуль
`<Aggregate>.Usecases` в `<bc>/<aggregate>/usecases.ex`: модули акторов его функции не копируют.
Read-модель по назначению держит свои модули так же — `<ReadModel>.<Actor>.Usecases` и
`<ReadModel>.Usecases` в её каталоге.

Операция над равноправными агрегатами SHOULD лежать в каталоге уровня контекста по имени операции —
`Project.Domain.<BC>.<Operation>.<Actor>.Usecases` в `<bc>/<operation>/<actor>/usecases.ex`, а не в
модуле одного из агрегатов: второй агрегат из имени не виден, и операцию ищут не там, где она
лежит.

- Операция над равноправными агрегатами — запись (`append` / `insert` / `update` / `save` /
  `delete`) в два агрегата и больше, ни один из которых не подчинён другому. Чтение соседа — не
  запись. Подчинённость определяется происхождением id: id подчинённого выводится из id главного,
  главный хранит id подчинённого, или подчинённый хранит id главного и без него не существует
  (черновик операции над агрегатом). Запись в главный и подчинённый — одна операция: она лежит в
  модуле usecases актора в каталоге того агрегата, чей id пришёл командой, — отметка в главном о
  действии над подчинённым — часть операции над подчинённым.
- Чтение без проверки доступа — модуль `<Aggregate>.Query` в каталоге агрегата, у read-модели по
  назначению — `<ReadModel>.Query` в её каталоге: доступ проверил usecase, который его зовёт.
  Хелпер чтения, общий для usecases агрегата (найти позицию, собрать контекст проверки), MAY лежать
  в нём: он только читает, а load и save остаются в самом usecase
  (`deps/core/docs/rules/20-agreements.md`, «Load/save агрегата — в одной функции»).
- Другой контекст читает данные контекста его экспортированным usecase, когда доступ решает право
  пользователя на эти данные, и его `Query` — когда доступ уже решил usecase вызывающего, а чтение
  — шаг его проверки или решения (реализация порта читает блокировку учётной записи, оформление
  заказа — что учётная запись клиента не заблокирована) либо дополнение его ответа (логин автора
  действия в ссылке на учётную запись). Такой `Query` входит в `exports` («Boundary») и отдаёт View.
  Точка входа на `Query` MUST NOT ссылаться — ей отдаёт данные модуль usecases с декларацией
  («Проверка доступа»; ADR-0053).
- View экспортированного `Query` владелец публикует любому контексту, который держит его в `deps`:
  поле, доступ к которому решает право пользователя, в такой View MUST NOT. Свежесть ответа
  (отставание проекции, добор промаха из потока) — контракт `Query` в его `@doc`.
- Usecase, который дополняет свой ответ `Query` другого контекста, MUST читать его одним вызовом на
  ответ — пачкой по всем id View или страницы, а не по вызову на строку, и MUST NOT отдавать View,
  поле которого ещё ждёт дополнения. Копия поля своей проекцией (`13-repos.md`, «Read-модель») —
  когда по нему нужны фильтр или сортировка (ADR-0061).
- Одна транзакция MUST писать один контекст, а usecase с записью агрегатов двух контекстов —
  MUST NOT: агрегат и репозиторий другого контекста не входят в его `exports`, а его usecase внутри
  своей транзакции связывает инварианты двух моделей одним откатом. Вторая запись — задача второго
  контекста, поставленная в той же транзакции его экспортированной функцией постановки («Что можно
  внутри `Transact.run`»), или реакция второго контекста на событие первого
  (`17-otp-concurrency.md`, «Место компонента»). Задача — когда первый контекст уже зависит от
  второго, реакция — когда второму нужны данные первого (`17-otp-concurrency.md`, «Фоновые
  задания»). Нужна атомарная запись двух контекстов — это одна модель, и контексты склеиваются
  (`deps/core/docs/adr/0038-one-context-per-transaction.md`).
- Задача оператора, которая заводит данные нескольких контекстов (стартовая инициализация
  `ProjectApp.Release.<Name>`), зовёт usecase каждого контекста его транзакцией, а взаимоисключение
  параллельного старта реплик держит сессионная блокировка `Core.Helper.Lock.with_advisory!/4`
  вокруг всех вызовов — не одна транзакция с `advisory_xact!/3`. Прерванный запуск доводит
  повторный: шаги задачи MUST быть идемпотентны (ADR-0048).
- Команда event-sourced агрегата MUST принимать `wait: :none | pos_integer()` последней опцией
  (`opts \\ []`, по умолчанию `:none`, ключ схемы — `Core.Es.Projection.wait_option/0`) и по ней
  после commit, вне транзакции, ждать проекцию литеральным `Projection.await/3` —
  `deps/core/docs/rules/22-projections.md`, «Read-after-write»:
  `Prefer` понимает каждая команда event-sourced агрегата (`15-web-api.md`, «Ожидание проекции»), а
  другой вызывающий, который после записи читает read-модель, — тем же `wait:`; вида вызывающего
  правило не различает. Команда агрегата без read-модели `wait:` не принимает: ждать нечего, и её
  исход — всегда `:accepted`.
- Команда над несколькими event-sourced агрегатами ждёт проекцию того агрегата, чьё представление
  отдаёт, и называет его в `@doc`; в `{:accepted, id, version}` — его ID и версия.
- Запрос `Query`, который зовёт другой контекст, MAY принимать тот же `wait:` и ждать проекцию
  **до** чтения: реакция на событие агрегата другого контекста читает его read-модель
  только этим запросом, а проекция и ReadRepo в `exports` не входят. Не дождался — ошибка ожидания,
  а не устаревшее представление (`deps/core/docs/rules/22-projections.md`, «Read-after-write»).
- Чтение доменного состояния агрегата без отставания проекции (решение другого контекста по
  состоянию учётной записи) — read-модель без таблицы над write-репозиторием агрегата и её
  `<ReadModel>.Query` (`13-repos.md`, «Read-модель»), а не экспорт репозитория.

```elixir
# плохо — оформление меняет корзину и заказ, а лежит в модуле корзины
defmodule Project.Domain.Orders.Cart.Client.Usecases do
  def checkout(cart_id, context), do: ...
end

# хорошо — операция над равноправными агрегатами — каталог по её имени
defmodule Project.Domain.Orders.Checkout.Client.Usecases do
  def checkout(cart_id, context), do: ...
end
```

```elixir
# плохо — транзакция отмены заказа аннулирует и счёт контекста Billing
Transact.run(DAO, fn ->
  with {:ok, _saved} <- @repo.save(order, context),
       do: Project.Domain.Billing.Invoice.System.Usecases.void(order.invoice_id, by, context)
end)

# хорошо — счёт аннулирует задача контекста Billing: её ставит его экспортированная функция, и
# задача появится только при commit заказа
Transact.run(DAO, fn ->
  with {:ok, _saved} <- @repo.save(order, context),
       do: Project.Domain.Billing.Invoice.Void.enqueue(order.invoice_id, by)
end)
```

Конвенция тела:

1. Проверка доступа — `check_user/2` декларации актора, до открытия транзакции.
2. Актор: `CurrentUser.get(context)` → `by` — там же, до транзакции.
3. Load → мутация домена → persist — внутри `Transact.run`.
4. `%Context{}` — последний из данных (`deps/core/docs/rules/20-agreements.md`, «Context — субъект
   первым, окружение последним»).

Проверка доступа и резолв актора MUST идти до открытия транзакции: проверка ходит в read-путь
модели прав, а тот в dev и prod MAY быть закеширован, и внепроцессный сайд-эффект внутри транзакции
запрещён. Транзакционности с самой командой проверка доступа не требует — отказ по правам это отказ
до начала работы. Доступ usecase MUST проверять через порт (см. «Проверка доступа»), а не чтением
модели прав.

Возвраты по CQS (`deps/core/docs/rules/20-agreements.md`):

| Вид | Возврат |
|---|---|
| Команда | `Result.unit()` |
| Команда-создание | MAY `{:ok, <Aggregate>.ID.t()}` — идентификатор генерирует домен |
| Команда, создание и upsert event-sourced агрегата | `{:ok, {:projected, <ReadModel>.View.t()}} \| {:ok, {:accepted, <Aggregate>.ID.t(), Version.t()}}` |
| Удаление event-sourced агрегата | `{:ok, {:projected \| :accepted, <Aggregate>.ID.t(), Version.t()}}` |
| Команда event-sourced агрегата без read-модели | `{:ok, {:accepted, <Aggregate>.ID.t(), Version.t()}}` |
| Пакетная команда event-sourced агрегата с пустым пакетом | `{:ok, :unchanged}` |
| Запрос | `Result.t(<ReadModel>.View.t())` — read-путь отдаёт представление |

Идентификатор созданного агрегата и версия после записи — результат собственного выполнения
команды, а не отступление от CQS (`deps/core/docs/rules/20-agreements.md`, «Разделение изменения и
чтения (CQS)»): без id вызывающий искал бы созданный агрегат отдельным запросом, а версию клиент
шлёт следующим `If-Match`. Прочие данные агрегата команда не возвращает.

Исход ожидания у команды event-sourced агрегата — тег результата:

- `:projected` — проекция дождалась: команда отдаёт представление, прочитанное после commit
  запросом чтения актора, — это исключение из CQS (`deps/core/docs/rules/20-agreements.md`, там
  же); создание и upsert — тоже: после них объект читается всегда. Удаление отдаёт `{id, version}`
  и в этом исходе: строку удалённого объекта проекция удаляет или оставляет, и форма исхода не
  должна от этого зависеть. Удаление — операция, после которой запрос актора объект не отдаёт;
  после которой отдаёт (архивирование, деактивация) — команда (ADR-0055);
- `:unchanged` — пакетная команда (вход — список изменений) получила пустой пакет: записи нет,
  ждать нечего, а агрегат-цель может быть не заведён, и версии у исхода нет. Только у пакетной
  команды: команда одного агрегата, чей `decide` не дал событий, отдаёт прежнюю форму
  `{id, version}` — версия нужна клиенту для следующего `If-Match` (ADR-0051);
- `:accepted` — `wait: :none`, `:projection_timeout`, `:projection_rebuilding` или отказ чтения
  представления после commit: запись применена, read-модель её ещё не видит или вызывающему её не
  отдаёт, и это успех, а не ошибка; повтор команды по нему MUST NOT
  (`deps/core/docs/rules/22-projections.md`, «Read-after-write»).

Резолв репозитория — `deps/core/docs/rules/13-repos.md`, «DI».

У команды **event-sourced** агрегата то же тело, но другой состав шагов: `get_decision` →
`Agg.execute/2` → `append` под одной транзакцией `Core.Es.Transact.run/2`, либо
`<Aggregate>.Process.execute` вместо неё. Версию после записи отдают оба пути: у
`Es.Transact.run` — поле `version` состояния из `Agg.execute/2`, у `Process.execute` — его
результат `{:ok, version}`. Отличия, которые видит
usecase (`13-repos.md`, «Event-sourced агрегат»):

- существование агрегата решает `decide` по `version: nil`, а не `:not_found` репозитория; явная
  `%Version{}` на незаведённом агрегате — ошибка домена, если `decide` команду отклоняет, и отказ
  предусловия `:version_mismatch`, если принимает;
- отказ хранилища (`:version_mismatch` с `source: :storage`) повторяется при любой ожидаемой
  версии, сверка ожидаемой версии (`source: :expected`) — нет; повтор даёт `Core.Es.Transact` или
  процесс агрегата (`13-repos.md`, «Повтор после отказа записи»);
- команду собирает usecase (`<Aggregate>.Cmd.<Name>` с `by` и `at` — `11-domain.md`);
- проекцию по `wait:` ждёт сам usecase — **после** commit, вне транзакции
  (`deps/core/docs/rules/22-projections.md`, «Read-after-write»).

```elixir
def command(%Agg.ID{} = id, %Version{} = version, %Context{} = context) do
  with :ok <- check_user(~w(update)a, context),
       {:ok, by} <- CurrentUser.get(context) do
    Transact.run(DAO, fn ->
      with {:ok, agg} <- @repo.get(id, version, context),
           {:ok, agg} <- Agg.mutate(agg, by),
           {:ok, _saved} <- @repo.save(agg, context) do
        :ok
      end
    end)
  end
end
```

```elixir
# event-sourced создание — исходы команды; запись — `get_decision` и `append` под
# `Es.Transact.run` в `write_open/3`, хелперы `awaited/2` и `projected/3` —
# `deps/core/docs/rules/22-projections.md`, «Read-after-write»
@opts_schema [wait: Core.Es.Projection.wait_option()]
@doc """
Открыть счёт.

## Опции

#{Core.Options.docs(@opts_schema)}
"""
def open(%Agg.Name{} = name, %Context{} = context, opts \\ []) do
  with :ok <- check_user(~w(create)a, context),
       {:ok, by} <- CurrentUser.get(context),
       {:ok, {id, version}} <- write_open(name, by, context) do
    case awaited(id, Keyword.fetch!(opts, :wait)) do
      :projected -> projected(id, version, context)
      :accepted -> {:ok, {:accepted, id, version}}
    end
  end
end
```

### Что можно внутри `Transact.run`

Транзакция удерживает соединение из пула и блокировки строк на всё время работы колбэка.

| Внутри `Transact.run` | Статус |
|---|---|
| запросы через `DAO` (repo и его flush событий и outbox) | MAY |
| enqueue фоновой задачи в той же транзакции | MAY — задача появится только при успешном commit |
| уничтожение ключа субъекта `Core.Es.Personal.destroy_key/3` | MAY — ключ уничтожен в момент commit (`23-personal-data.md`, «Usecase уничтожения») |
| HTTP-вызовы, publish в брокер, обращения к объектному хранилищу | MUST NOT |
| кеш и прочие внепроцессные сайд-эффекты | MUST NOT |
| `:timer.sleep`, ожидание внешнего события, ожидание проекции | MUST NOT |
| команда процесса агрегата (`<Aggregate>.Process.execute`) | MUST NOT — она идёт своей транзакцией |

Побочный эффект после успешной записи — `Core.Helper.AfterCommit.register/1` либо отдельным
шагом вызывающего. Каскад с внешним вызовом посередине MUST разбиваться на отдельные
транзакции, а не оборачиваться одной вокруг всего.

Границы, которые ходят по сети, MUST звать `Core.Helper.Transact.warn_in_transaction/1`:
нарушение попадает в лог как `error`, а не всплывает деградацией пула под нагрузкой.

## Слои и зависимости

```mermaid
flowchart TB
  Web["Web: Controller / Presenter"]
  Worker["Воркеры, подписчики, mix-таски"]
  UC["Usecases"]
  Domain["Domain: Aggregate"]
  Repo["Repo / ReadRepo"]
  Store["Event store / Outbox"]
  DAO["DAO"]

  Web --> UC
  Worker --> UC
  UC --> Domain
  UC --> Repo
  Repo --> Store
  Repo --> DAO
  Store --> DAO
```

- Web вызывает usecases: мутации domain и вызовы repo / DAO из web — MUST NOT; разбор параметров
  в Prim и режима ожидания `wait:` из `Prefer` — MAY (`15-web-api.md`). Проекцию web не ждёт: её
  нет в `exports` контекста, и ждёт usecase.
- Воркеры, подписчики и mix-таски — такие же вызывающие, как web: оркестрация прогона, но не
  доменные мутации.
- Usecases оркестрируют domain и репозитории; доступ проверяют здесь, через порт `Project.Authz`.
- Domain не пишет в БД и не знает про Ecto.
- Repo пишет состояние и — при наличии — события с outbox в одной транзакции.
- Command-путь работает с агрегатом на доменных Prim, query-путь — с `<ReadModel>.View`
  из примитивных значений (`13-repos.md`).

## Связанные правила

- Домен, Codec, `ContextFactory` — `11-domain.md`
- Ошибки и их границы — `12-errors.md`
- Репозитории и DI — `13-repos.md`
- События и outbox — `14-events-outbox.md`
- Web API — `15-web-api.md`
- Дерево процессов — `17-otp-concurrency.md`
- Пайплайн проверок — `20-agreements.md`
