# Репозитории приложения

- **Область.** `lib/project/domain/<bc>/<aggregate>/{repo,event,cmd,schema,specs}*`,
  `<aggregate>/<name>_key.ex`, каталоги read-моделей
  `<bc>/<read_model>/{view,schema,specs,read_repo,projection}*`, подкаталоги актора
  `<aggregate>/<actor>/{repo,read_repo,view}*`, `lib/project/infra/dao.ex`, DI-ключи репозиториев в
  `config/**`.
- **Читать перед.** Новым репозиторием, Ecto-схемой, read-моделью, View, проекцией, Specs, модулем
  ключа, событием или командой; правкой `default_filters`, `constraint_errors`,
  `key_reservations:` и DI.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Контракты `use Core.Repo{,.Pg,.Pg.StateStored,.Pg.Schema}`, `use Core.Es.Aggregate.Repo{,.Pg}`,
`Core.Repo.Sc`, `Core.View`, Specs и `Core.Es.Store` нормирует `deps/core/docs/rules/13-repos.md`,
проекции — `deps/core/docs/rules/22-projections.md`. Здесь — раскладка и решения приложения.

## Раскладка

Деревья ниже — примеры правила «путь файла = имя модуля» (`10-architecture.md`, «Раскладка»).
Всё, что относится к агрегату, MUST лежать **внутри** его каталога; файлов `<aggregate>_repo.ex` и
модулей `<Aggregate>Repo` не бывает. Чтение раскладывается по read-моделям («Read-модель»):

```text
<bc>/<aggregate>.ex                       # агрегат
<bc>/<aggregate>/__prims__.ex             # Prim, Enum и доменные struct'ы агрегата (11-domain.md)
<bc>/<aggregate>/<prim>.ex                # опционально: примитив нужен вне владельца или цикл
<bc>/<aggregate>/errors.ex                # каталог ошибок
<bc>/<aggregate>/schema.ex                # каноническая схема таблицы: write и read
<bc>/<aggregate>/<child>/schema.ex        # дочерняя таблица <Aggregate>.<Child>.Schema
<bc>/<aggregate>/specs.ex                 # общие фрагменты запросов write и read
<bc>/<aggregate>/repo.ex                  # write behaviour
<bc>/<aggregate>/repo/pg.ex               # use Repo.Pg (без событий) / Repo.Pg.StateStored
<bc>/<aggregate>/repo/pg/specs.ex         # только реальное отличие write-запроса
<bc>/<aggregate>/event.ex                 # семейство событий: use Core.Es.Event.Family, @type t
<bc>/<aggregate>/event/<name>.ex          # одно событие; своя нагрузка — вложенный Payload
<bc>/<aggregate>/event/codec.ex           # кодек событий
<bc>/<aggregate>/outbox.ex                # маппинг событий в очередь
```

Event-sourced агрегат добавляет к этому свои модули и **не имеет** схемы состояния:

```text
<bc>/<aggregate>/cmd.ex                   # семейство команд: @moduledoc, @type t
<bc>/<aggregate>/cmd/<name>.ex            # одна команда: use Core.Es.Cmd
<bc>/<aggregate>/repo{.ex,/pg.ex}         # use Core.Es.Aggregate.Repo{,.Pg}
<bc>/<aggregate>/process.ex               # опционально: use Core.Es.Aggregate.Process
<bc>/<aggregate>/<name>_key.ex            # опционально: use Core.Es.KeyReservation
```

- Схема таблицы одна и MUST лежать в корне владельца таблицы: у state-stored агрегата —
  `<Aggregate>.Schema` (`<aggregate>/schema.ex`), у отдельной read-модели — `<ReadModel>.Schema`
  (`<read_model>/schema.ex`); дочерняя сущность — `<Aggregate>.<Child>.Schema` в
  `<aggregate>/<child>/schema.ex` рядом с сущностью. При совпадении таблицы и формы строки write
  `Repo.Pg` и `ReadRepo` MUST использовать эту каноническую схему; отдельная `Repo.Pg.Schema` MUST
  NOT. Каноническая state-stored схема несёт write-API (`changeset/2`, `to_entity`/`to_model`,
  `use Core.Repo.Pg.Schema, entity:`), read-путь его не зовёт. У event-sourced агрегата и
  read-модели без state-stored write-репозитория корневая схема — обычный `Ecto.Schema` без
  write-API. Узкая read-only — под `ReadRepo.Pg.Schema` (`<ReadModel>.ReadRepo.Pg.Schema`) только
  при отличии формы строки.
- Своего хранилища событий у агрегата нет — `deps/core/docs/rules/13-repos.md`,
  «Хранилище событий (`Core.Es.Store`)».
- Кодек событий, `Outbox`, репозиторий записи и read-модель агрегата лежат в его каталоге и общие
  для всех акторов: в подкаталог актора `<aggregate>/<actor>/` переезжают только его репозитории и
  View — вместе со своим ACL-фильтром или своей формой данных, а не заранее («Репозитории
  актора»; `10-architecture.md`, «Состав контекста»).
- Алиас доменного репозитория и канонической схемы — `20-agreements.md`, «Алиасы приложения».

### Read-модель

Read-модель — единица раскладки чтения: View, ReadRepo и проекция, которая пишет её таблицы, MUST
лежать в одном каталоге `<bc>/<read_model>/`: read-модель агрегата — в его каталоге, не по
агрегату — в каталоге по назначению на уровне контекста (`10-architecture.md`, «Состав
контекста»). Правка read-модели затрагивает одно место, а её пересборка — только её таблицы.
Решение — ADR-0123.

- `ReadRepo` — единственный контракт чтения read-модели; `Repo` (запись) остаётся приватным всегда.
  Если read-модель читает другой контекст, контекст экспортирует узкий `ReadRepo`; если её читают
  только свои usecases — `ReadRepo` не экспортируется. Свои usecases читают его напрямую, другой
  контекст — через `Core.Config.repo!(ReadRepo)` с литералом модуля (`10-architecture.md`,
  «Usecases»).
- Экспортированный `ReadRepo` не несёт декларации `use Project.Authz` и `check_access`: доступ
  проверяет usecase вызывающего. Его `View` MUST NOT содержать поля, доступ к которым решает право
  пользователя. `ReadRepo` не точка входа: точки входа на него MUST NOT ссылаться; автоматической
  проверки `entry-read` нет — это норма ревью. Свежесть ответа экспортированного `ReadRepo`
  (отставание проекции, добор промаха из потока) — контракт `ReadRepo` в его `@doc`.
- У read-модели MAY быть несколько `ReadRepo` по назначению: основной `<ReadModel>.ReadRepo` и
  `<ReadModel>.<Purpose>.ReadRepo` в подкаталоге `<purpose>/` с узким `View`
  `<ReadModel>.<Purpose>.View`; у актора с той же формой данных `View` остаётся общим
  («Репозитории актора»). Имя `ReadRepo` различает контракты по назначению, а `View` — по форме
  данных.
- Каноническая схема принадлежит таблице и MUST лежать в корне владельца таблицы —
  `<Aggregate>.Schema` у state-stored агрегата или `<ReadModel>.Schema` (`schema.ex`) у
  read-модели, независимо от числа `ReadRepo` и наличия проекции. Она описывает таблицу, набор
  колонок, типы/`Ecto.Enum`-значения и маппинг строки; write `Repo.Pg` и `ReadRepo`, читающие одну
  таблицу с той же формой строки, MUST использовать её одну, а идентичная копия схемы или
  отдельная `Repo.Pg.Schema` MUST NOT. Каноническая state-stored схема содержит блок `schema`,
  `changeset/2`, `to_entity/1`, `to_model/1` и `use Core.Repo.Pg.Schema, entity: ..., id: ...`;
  `ReadRepo` её читает, но write-API не зовёт. У read-модели event-sourced агрегата или проекции
  без state-stored write-репозитория каноническая схема — обычный `Ecto.Schema` без write-API и с
  `@type t` руками. `to_view/1` каждого `ReadRepo` остаётся у него — в его `.Pg` — и передаётся в
  `use Core.Repo.Pg` опцией `to_view:` вместе с `to_id:` (захват `dump_id/1` из `.Pg` или
  сгенерированного на state-stored схеме). Дочерняя сущность агрегата с отдельной таблицей
  получает каноническую `<Aggregate>.<Child>.Schema` в `<aggregate>/<child>/schema.ex` рядом с
  сущностью и использует её и `children:`, и чтением; отдельная read-модель —
  `<OtherReadModel>.Schema`. Узкая read-only `<ReadModel>.ReadRepo.Pg.Schema` (у `<purpose>` — в
  его `<purpose>/read_repo/pg/`) заводится, когда нужен поднабор колонок, другая форма строки,
  другой маппинг или независимость от полной read-модели; она MAY объявлять `to_view/1` в себе и
  использовать `use Core.Repo.Pg.Schema, view:`. Схема другой read-модели/контекста как своя MUST
  NOT; исключение — вложенная read-only схема таблиц своего контекста (ниже).
- Канонические `Specs` принадлежат владельцу таблицы и MUST лежать в корне —
  `<Aggregate>.Specs` у state-stored агрегата или `<ReadModel>.Specs` (`specs.ex`) у read-модели:
  `base_query`, общие предикаты, фильтры и ACL, которые write-репозиторий и несколько `ReadRepo`
  композируют (`dynamic(^a() and ^b())`), а не копируют. `Specs` строится над одной конкретной
  схемой своей таблицы/read-модели; у другой схемы, таблицы, read-модели или контекста — свои
  `Specs`. `Repo.Pg.Specs` (`repo/pg/specs.ex`) допустимы только для реального write-отличия
  запроса; локальные `Specs` `ReadRepo` — `read_repo/pg/specs.ex` (у `<purpose>` — в его
  подкаталоге): только уникальные для него фильтры, сортировки, `select` или `Specs` узкой схемы.
  Одинаковый предикат, `base_query` и `default/1` ACL MUST NOT копироваться; write-репозиторий,
  композирующий корневые предикаты и ACL, не зависит от `ReadRepo`. Actor-специфичный `default/1`
  остаётся в `Specs` актора и композирует общие фрагменты. `<Aggregate>.Schema`/`<ReadModel>.Schema`
  и корневые `Specs` — обычные статические модули, не фасад и не вызов другого `ReadRepo`.
- `ReadRepo` MUST NOT вызывать или делегировать чтение другому `ReadRepo`: его `.Pg` сам выполняет
  запрос через `DAO`/`Repo.Pg` и свои или общие `Specs`. Исключение — инфраструктурный кеширующий
  фасад `.Cached`: он оборачивает store, своих `Specs` и схемы не имеет и запрос не собирает
  (`16-caching.md`).
- Исключения из общих правил `ReadRepo` сохраняются явно: `.Cached` (фасад без своих `Specs` и
  схемы), read-модель без таблицы (без Ecto-схемы и `Specs`, значение собирается на чтении),
  состояние на версии (`Core.Es.Aggregate.ReadRepo`/`.Pg` и ручной `ReadRepo` —
  `deps/core/docs/rules/13-repos.md`, «Состояние на версии»), вложенная read-only схема своего
  контекста (ниже в этом разделе). Эти исключения не вызывают другой `ReadRepo`: `.Cached`
  делегирует в store, а состояние на версии читает поток или write-репозитории.

```elixir
# плохо — одна таблица и форма строки, а схема скопирована в Repo.Pg.Schema или во второй ReadRepo
defmodule Project.Domain.<BC>.Order.Repo.Pg.Schema do ... end
defmodule Project.Domain.<BC>.Order.Admin.ReadRepo.Pg.Schema do ... end

# хорошо — каноническая схема в корне владельца таблицы, узкая — только если нужна своему ReadRepo
defmodule Project.Domain.<BC>.Order.Schema do ... end

# канонические фрагменты — в корне владельца таблицы, локальные только дополняют уникальным
defmodule Project.Domain.<BC>.Order.Specs do
  def base_query, do: ...
  def only_own(%Context{} = context), do: ...
end
```

```text
<bc>/<read_model>/
  view.ex                                      # View + вложенный View.Codec (dump-only)
  schema.ex                                    # каноническая схема таблицы: общая с write при той же форме строки
  <child>/schema.ex                            # дочерняя каноническая схема <ReadModel>.<Child>.Schema
  specs.ex                                     # канонические base_query, предикаты, фильтры и ACL (общие с write)
  read_repo.ex                                 # read behaviour (only: :read, view:)
  read_repo/pg{,/schema.ex}                    # .Pg; узкая read-only схема только при поднаборе/другой форме
  read_repo/pg/specs.ex                        # локальные Specs: узкая схема, уникальные фильтры/сортировки/select
  read_repo/{cached,invalidator}.ex             # опционально: кеш (16-caching.md), дерево — библиотеки
  resolver.ex                                  # опционально: резолвер подписей (11-domain.md, «Резолвер подписей»)
  <purpose>/view.ex, read_repo.ex              # опционально: ещё один ReadRepo по назначению и его View
  <purpose>/read_repo/pg{,/schema.ex}          # его .Pg и узкая read-only схема, если нужна
  <purpose>/read_repo/pg/specs.ex              # его локальные Specs
  projection.ex                                # use Core.Es.Projection, если таблицы пишет проекция
```

- Имя read-модели — по назначению (`Backlog`, `Delivery`); по умолчанию — имя агрегата, и тогда
  каталог общий с агрегатом: `<aggregate>/view.ex` рядом с `repo.ex`.
- `ReadRepo` по назначению в `<purpose>/` повторяет структуру `.Pg` и локальных `Specs` в своём
  подкаталоге, композируя каноническую схему таблицы и `Specs`; узкую схему и локальные `Specs`
  держит у себя.
- Кеш read-модели — `read_repo/cached.ex` и `read_repo/invalidator.ex`; своего `supervisor.ex`
  у него MUST NOT: дерево `Core.Cache.ReadRepo.Supervisor` ставится в `children/0` контекста
  (`16-caching.md`, `17-otp-concurrency.md`).
- Строка read-модели — один агрегат (его id и `version`), а поля других агрегатов в ней — копии,
  которые проекция берёт из их событий: такая read-модель лежит у этого агрегата, даже если её
  проекция слушает события нескольких. Своё имя и свой каталог нужны, когда строка не равна
  агрегату (очередь, сводка, строка на пару агрегатов): тогда read-модель MUST NOT лежать под одним
  из них.
- ReadRepo MAY читать таблицы чужой read-модели своего контекста (join, подзапрос) своей вложенной
  read-only схемой `<ReadModel>.ReadRepo.Pg.Schema.<Other>` только с нужными полями, а если View
  вкладывает `<Other>.View` целиком — ассоциацией на `<Other>.Schema` и статическим вызовом
  `to_view/1` того `ReadRepo` (его `.Pg` или узкой схемы), который отдаёт `<Other>.View`: копия
  схемы и маппинга всех полей разошлась бы с владельцем. Это исключение из запрета
  `ReadRepo → ReadRepo`, а не вызов другого `ReadRepo` для чтения: его `to_view/1` — статический
  маппер строки в `<Other>.View`. Таблицы read-модели другого
  контекста ReadRepo читать MUST NOT: join по имени таблицы не видят ни сборка, ни линтер, и
  зависимость от чужой модели обходит публичные роли её контекста (`10-architecture.md`,
  «Направления зависимостей»). Поле другого контекста для показа usecase берёт его экспортированный
  `ReadRepo` (через `Core.Config.repo!/1`), а когда по полю нужны фильтр или сортировка — проекция
  копирует его себе из экспортированных событий (`10-architecture.md`, «Usecases»;
  `deps/core/docs/adr/0038-one-context-per-transaction.md`). Join через таблицы двух проекций видит
  их разное отставание: usecase, который по `wait:` отдаёт свежую строку, ждёт и проекцию
  присоединённой таблицы (`deps/core/docs/rules/22-projections.md`, «Read-after-write»).

  ```elixir
  # плохо — ReadRepo заказов присоединяет таблицу read-модели контекста Billing
  from o in Order.Schema,
    join: i in "invoices", on: i.order_id == o.id,
    select: %{o | invoice_status: i.status}

  # хорошо — статус счёта копирует своя проекция из экспортированного события Billing
  def project(%Project.Domain.Billing.Invoice.Event.Paid{} = event),
    do: set_invoice_status(event, :paid)
  ```
- Read-модель без таблицы — значение, которое `ReadRepo` собирает на чтении сворачиванием потоков
  (эффективные права пользователя по его ролям), — MAY читать write-репозитории (`get`, `get_many`),
  если своей проекции у неё нет. Как любая read-модель, она только отдаёт данные: решение над ними
  (есть ли доступ) принимает тот, кто её читает, — реализация порта проверки доступа
  (`10-architecture.md`, «Проверка доступа»). Это исключение из «Read» свода библиотеки
  (`deps/core/docs/rules/13-repos.md`): своей Ecto-схемы и `Specs` у неё нет, `use Core.Repo.Pg`
  она не объявляет, реализация `ReadRepo` — обычный модуль над write-репозиториями. Отдаётся она
  `<ReadModel>.View` из примитивных значений, лежит там же, где read-модель с таблицей; кеш — по
  `16-caching.md`.

  Состояние event-sourced агрегата на версии — не read-модель без таблицы: его читает пара
  `use Core.Es.Aggregate.ReadRepo` / `use Core.Es.Aggregate.ReadRepo.Pg` по адресу версии, наружу
  отдавая только View (`deps/core/docs/rules/13-repos.md`, «Состояние на версии»).

  Читателю, которому отставание проекции недопустимо (решение другого контекста по состоянию
  учётной записи), такая read-модель MAY отдавать состояние агрегата и рядом с его проецируемой
  read-моделью: каталог по назначению на уровне контекста, View и экспортированный `ReadRepo` без
  декларации доступа — свои: его зовёт usecase другого контекста, который доступ уже проверил
  (`10-architecture.md`, «Usecases»). Агрегат и write-репозиторий — непубличные роли контекста:
  другой контекст видит View, а не состояние.

  Если её не отдаёт публичная роль (например, её читает только реализация порта проверки доступа),
  она MAY возвращать вместо View неизменяемое доменное значение — struct на Prim и `Core.Enum`, не
  агрегат: значения write-репозиториев уже валидны, и View из примитивов была бы второй формой без
  читателя. Презентер по-прежнему получает только View (`15-web-api.md`, «Presenters»).

  ```elixir
  # плохо — доменное значение уходит наружу: презентер получил не View
  with {:ok, access} <- @access_read_repo.get(user_id, context),
    do: render(conn, access)

  # хорошо — значение читает только реализация порта проверки доступа, наружу уходит решение
  with {:ok, access} <- @access_read_repo.get(user_id, context),
       do: Access.allows?(access, action)
  ```
- Чтение state-stored агрегата из его собственной таблицы (каноническая схема и `Specs` таблицы,
  общие с write-путём, без проекции) MUST лежать в каталоге агрегата: таблица принадлежит
  агрегату.
- Read-модель с дочерними сущностями хранит их нормализованными таблицами (`<ReadModel>.Schema`
  родителя и `<Aggregate>.<Child>.Schema` дочерней сущности; проекция пишет обе, внешних ключей
  между таблицами проекций нет, `clear/0` чистит обе) или jsonb-коллекцией в строке родителя
  (дочерней схемы нет, `View` использует форму). Самостоятельный список, очередь или поиск
  дочерних сущностей — отдельная read-модель со своими `Schema`, `Specs`, `View`, `ReadRepo`,
  `Projection`.
- View лежит в каталоге read-модели, а не под ReadRepo: его видят behaviour, usecase, презентер и
  кеш.

```text
# плохо — чтение агрегата в трёх местах, отдельный проектор, схема второго агрегата вместо его
# собственной read-модели
<bc>/order/view.ex
<bc>/order/read_repo/pg/projector.ex
<bc>/order/read_repo/pg/schema/shipment.ex
<bc>/projection.ex

# хорошо — read-модель агрегата в его каталоге, read-модель двух агрегатов — в своём
<bc>/order/{view,schema,specs,read_repo,projection}.ex # строка — заказ, поля отгрузки — копии
<bc>/order/read_repo/pg{,/schema.ex}                  # .Pg; узкая схема, если нужна
<bc>/backlog/{view,schema,specs,read_repo,projection}.ex  # строка — не заказ и не отгрузка
<bc>/backlog/read_repo/pg{,/schema.ex}
```

### Событие и команда

- Событие (у агрегата любого вида) и команда MUST лежать каждое в своём файле
  `event/<name>.ex` / `cmd/<name>.ex`, сколько бы их ни было у агрегата; своя нагрузка события —
  вложенный `Payload` в том же файле. Имя модуля раскладка не меняет: `<Aggregate>.Event.<Name>`,
  `<Aggregate>.Cmd.<Name>`.
- `event.ex` и `cmd.ex` — семейство: `@moduledoc`, `@type t` — объединение `t` членов — и
  помощники приложения над семейством (`name/1`, `names/0`). Вложенные `defmodule` событий и
  команд в них MUST NOT. `t` события даёт `use Es.Event`; команда объявляет `@type t` сама,
  рядом со struct.
- Семейство событий — `use Core.Es.Event.Family, aggregate:, aggregate_id:, by:, codec:`
  (`deps/core/docs/rules/11-domain.md`, «Семейство событий (`Core.Es.Event.Family`)»); событие
  ссылается на него `family: <Aggregate>.Event`.

Почему: модуль находится по имени без чтения файла, а порог «одним файлом, пока он маленький»
произволен — агрегат на границе переезжал бы туда и обратно.

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `module-path`: модуль
`Project.Domain.<BC>.<Aggregate>.{Event,Cmd}.<Name>`, вложенный в семейство (кодек семейства —
не член).

```elixir
# плохо — <aggregate>/event.ex: события вложены в семейство
defmodule Project.Domain.<BC>.<Aggregate>.Event do
  defmodule Opened do
    defmodule Payload do ... end

    use Core.Es.Event,
      family: Project.Domain.<BC>.<Aggregate>.Event,
      payload: Payload
  end

  @type t :: Opened.t() | Closed.t()
end

# хорошо — <aggregate>/event/opened.ex
defmodule Project.Domain.<BC>.<Aggregate>.Event.Opened do
  alias Project.Domain.<BC>.<Aggregate>

  defmodule Payload do ... end

  use Core.Es.Event,
    family: <Aggregate>.Event,
    payload: Payload
end

# хорошо — <aggregate>/event.ex
defmodule Project.Domain.<BC>.<Aggregate>.Event do
  @moduledoc "События агрегата."

  alias Project.Domain.<BC>.<Aggregate>
  alias Project.Domain.<BC>.<Aggregate>.Event.Closed
  alias Project.Domain.<BC>.<Aggregate>.Event.Opened
  alias Project.Domain.Users.User

  use Core.Es.Event.Family,
    aggregate: <Aggregate>,
    aggregate_id: <Aggregate>.ID,
    by: User.ID,
    codec: <Aggregate>.Event.Codec

  @type t :: Opened.t() | Closed.t()
end
```

### Репозитории актора

Репозитории актора заводятся под его ACL-фильтр (`10-architecture.md`, «Состав контекста») и лежат
в его подкаталоге каталога агрегата: `<aggregate>/<actor>/repo*` — `<Aggregate>.<Actor>.Repo`,
`<aggregate>/<actor>/read_repo*` — `<Aggregate>.<Actor>.ReadRepo`. Без своего фильтра актор читает
и пишет репозитории каталога агрегата.

- ReadRepo актора, который отличается от общего только ACL-фильтром, — в подкаталоге актора лежат
  только `read_repo*` и `read_repo/pg/specs.ex` с actor-специфичным `default/1`, композирующим
  общие фрагменты; таблица, проекция, View, каноническая схема и `Specs` таблицы остаются общими
  у владельца таблицы. Копия таблицы и проекции на актора MUST NOT; своя View актора
  (`<aggregate>/<actor>/view.ex`) — только при своей форме данных; узкая read-only схема актора —
  только при поднаборе/другой форме строки (`read_repo/pg/schema.ex` подкаталога актора).
- Репозиторий записи актора читает через `use Core.Repo.Pg` со своими `default_filters`, а запись
  делегирует в `<Aggregate>.Repo.Pg`: usecase актора получает агрегат только через свой
  репозиторий, и чужая запись даёт `:not_found` без проверки на каждом call site. Узкий актор MAY
  не иметь `insert` — только `update`; `save` требует `insert` и `update` в том же наборе
  (`deps/core/docs/rules/13-repos.md`).
- State-stored агрегат с событиями пишет `use Core.Repo.Pg.StateStored` каталога агрегата; у
  event-sourced агрегата репозитория записи актора нет («Event-sourced агрегат»).

```elixir
alias Project.Domain.<BC>.<Aggregate>

def insert(%<Aggregate>{} = agg, %Context{} = context, opts \\ []),
  do: <Aggregate>.Repo.Pg.insert(agg, context, opts)
```

## Write и read

| Путь | Что отдаёт | Кто зовёт |
|---|---|---|
| `<Aggregate>.Repo` | агрегат на доменных Prim | usecases команд, включая внутренний `get` перед мутацией |
| `<ReadModel>.ReadRepo` | `<ReadModel>.View` из примитивных значений | свои usecases и usecases другого контекста через `Core.Config.repo!/1`, когда `ReadRepo` экспортирован |

- Write-репозиторий содержит то, что нужно command-flow: `get` / `get!`, `insert` / `update` /
  `save` / `delete`, у event-sourced агрегата — `append`. `count` / `page` / `exists?` в него
  не входят: это отдача наружу.
- При совпадении таблицы и формы строки write-репозиторий и `ReadRepo` MUST читать одну
  каноническую схему таблицы и композировать общие корневые `Specs`; разделение операций держат
  контракты `Repo`/`ReadRepo`, `to_entity`/`to_view` и отсутствие write-методов у `ReadRepo`, а не
  две Ecto-схемы (`deps/core/docs/rules/13-repos.md`, «Schema»; ADR-0125).
- `list` / `find_many` / `get_many` в write-репозитории MAY — только когда команда мутирует
  множество агрегатов и метод служит **источником для mutate**, либо его зовёт `ReadRepo`
  read-модели без таблицы («Read-модель»). Загрузка пачки и её сохранение
  живут в теле одной функции (`deps/core/docs/rules/20-agreements.md`, «Load/save агрегата»).
- Кандидатов изменяющего фонового прогона MAY выбирать `ReadRepo` —
  `deps/core/docs/rules/13-repos.md`, «Read (`<Aggregate>.ReadRepo`)».
- Кастомный `get_by_*`, объявление read-репозитория, каноническая схема таблицы и
  `shadow_copy?: false` — `deps/core/docs/rules/13-repos.md`, «Read/Write репозитории».

## Вид агрегата

Вид выбирается **на агрегат**, оба остаются в приложении. Контракты обоих write-путей —
`deps/core/docs/rules/13-repos.md`; здесь — на чём основан выбор.

| Вид | Write-путь | Когда |
|---|---|---|
| state-stored | `use Core.Repo.Pg` / `Core.Repo.Pg.StateStored` | состояние важнее пути к нему; нужны произвольные выборки и уникальные индексы по состоянию |
| event-sourced | `use Core.Es.Aggregate.Repo.Pg` | важен сам ход изменений: аудит, пересчёт read-модели, восстановление решения задним числом |

- Агрегат без событий вообще (`use Core.Repo.Pg`) заводится осознанно и с записанной причиной
  (`11-domain.md`).
- Смена вида — переписывание агрегата, а не опция репозитория: у event-sourced нет строки
  состояния, `insert` / `update` / `save` и `delete` отсутствуют, а удаление — доменное событие.

## Event-sourced агрегат

Один репозиторий в каталоге агрегата, тело команды `get_decision` → `Agg.execute/2` → `append`,
следующая команда без повторного чтения, отсутствие `:not_found` и команда на несколько агрегатов
путём usecase → repo — `deps/core/docs/rules/13-repos.md`, «Write event-sourced агрегата».

Проверять существование соседнего агрегата usecase MUST по `version: nil` его состояния, а не по
строке read-модели: её пишет проекция асинхронно.

### Повтор после отказа записи

Запись MAY получить `:version_mismatch` без конфликта версии — страж `xid` хранилища отвергает
запись, если конкурент по тому же потоку закоммитил событие транзакции с `xid` больше её
собственного (`deps/core/docs/rules/13-repos.md`, «Хранилище событий (`Core.Es.Store`)»). Это
отказ хранилища: в detail у него `source: :storage`, а у сверки ожидаемой версии —
`source: :expected`.

Повторяется отказ хранилища при **любой** ожидаемой версии, включая явную `%Version{}` из
`If-Match`: чтение по ней прошло, значит клиент видел актуальное состояние. Сверка ожидаемой
версии MUST NOT повторяться — повтор её не исправит. Ожидаемая версия в решении о повторе не
участвует.

Повтор MUST давать библиотека — `Core.Es.Transact.run/2` в теле usecase, аннотация `@transact`
(`use Core.Transact`) либо `Core.Es.Aggregate.Process` («Процесс агрегата»); своя обёртка над
`Transact.run` в приложении MUST NOT. Тело команды и колбэк MUST быть идемпотентными: повтор зовёт
их заново. Предел повторов и его исчерпание — `warning`, каждый повтор — `debug`
(`deps/core/docs/rules/20-agreements.md`, «Логирование»). Правило и цена —
`deps/core/docs/rules/13-repos.md`, «Транзакция команды (`Core.Es.Transact`)» и
«Аннотация `@transact` (`Core.Transact`)».

```elixir
# плохо — своя обёртка повтора: об отказе соседнего потока она не знает
Project.Transact.run(version, fn -> ... end)

# хорошо — вручную
Core.Es.Transact.run(fn -> ... end)

# хорошо — аннотацией над usecase-функцией: та же транзакция и повтор
defmodule Project.Domain.<BC>.<Aggregate>.Take do
  use Core.Transact

  @transact []
  def run(id, version, command, context), do: ...
end
```

### Процесс агрегата

`use Core.Es.Aggregate.Process, repo: <Aggregate>.Repo` (`<aggregate>/process.ex`) исполняет
команду одного агрегата вместо тела usecase. Колбэк, `enabled: false` и запрет вызова внутри
`Transact.run` — `deps/core/docs/rules/13-repos.md`, «Процесс агрегата».

- Элемент `{<Aggregate>.Process, process_opts(<Aggregate>.Process)}` ставит дерево приложения;
  процесс объявляет `processes/0` модуля `<BC>.Supervision`, список и опции собирает
  `ProjectApp.Application` (`17-otp-concurrency.md`, «Объявления контекста»).
- Сопутствующие записи (постановка фоновой задачи, строка соседней таблицы) идут колбэком
  `fun.(events)`; что в нём допустимо — `10-architecture.md`, «Что можно внутри `Transact.run`».

### Снапшоты

`snapshot: [every: N]` включается по замеру, а не заранее: снапшот — кэш, и его цена — вторая
запись после commit. Шаги замера и куда идут его цифры — `20-agreements.md`, «Решения о
производительности»; здесь — что мерить.

- Повод — длительность загрузки `project_prom_ex_es_aggregate_load_duration_milliseconds` и длина
  свёртки `project_prom_ex_es_aggregate_fold_events`: распределение длин потоков задаёт размеры
  сценария.
- Параметр — сценарий `bench/snapshot_bench.exs`: загрузка агрегата на длинах из повода, без
  снапшота и со снапшотом. Хвост после снапшота короче `every`, поэтому `every:` — наибольшая
  длина, загрузка которой без снапшота ещё укладывается в бюджет. Прогон со снапшотом меряет
  лучший случай — пустой хвост; худший, хвост `every − 1`, стоит как прогон без снапшота на этой
  длине.
- Ожидание в коммите — p99 длины свёртки не выше `every`.

Сценарий гоняет рабочий `<Aggregate>.Repo.Pg` дважды — до `snapshot:` и с ним — и сравнивает
второй прогон с сохранённым первым (`save:` / `load:` benchee). Второй репозиторий агрегата ради
замера MUST NOT: репозиторий event-sourced агрегата один (`deps/core/docs/rules/13-repos.md`,
«Write event-sourced агрегата (`use Core.Es.Aggregate.Repo.Pg`)»).

```elixir
# bench/snapshot_bench.exs: `mix run bench/snapshot_bench.exs plain` без `snapshot:`
# у `<Aggregate>.Repo.Pg`, затем `mix run bench/snapshot_bench.exs snapshot` — с ним
alias Core.Context
alias Project.Domain.<BC>.<Aggregate>

[tag] = System.argv()

# команды агрегата, дающие поток из n событий
commands = fn n -> [%<Aggregate>.Cmd.Open{...} | for(i <- 2..n//1, do: %<Aggregate>.Cmd.Rename{...})] end

stream = fn n ->
  id = <Aggregate>.ID.new()
  {:ok, {events, _state}} = <Aggregate>.execute(%<Aggregate>{id: id}, commands.(n))
  :ok = <Aggregate>.Repo.Pg.append(events, Context.new())
  id
end

Benchee.run(
  %{"load" => fn id -> {:ok, _} = <Aggregate>.Repo.Pg.get(id, :current, Context.new()) end},
  inputs: %{"10" => 10, "100" => 100, "1000" => 1_000, "10000" => 10_000},
  before_scenario: stream,
  save: [path: "tmp/snapshot.benchee", tag: tag],
  load: "tmp/snapshot.benchee"
)
```

Подъём `version:` снапшота — `deps/core/docs/rules/13-repos.md`, «Снапшоты».

Снапшот агрегата с ПДн в событиях — только когда все ПДн-места плана, включая вложенные, под
`:aggregate_id`; он шифруется под ключом субъекта и после уничтожения ключа не пишется —
`deps/core/docs/rules/23-personal-data.md`, «Форма в хранении и доставке».

### Уникальность без индекса состояния

У event-sourced агрегата уникального индекса по состоянию нет: строки пишет проекция, а её
`clear/0` очищает таблицу при пересборке. Поэтому неизменяемый естественный ключ агрегата MUST
задавать **id его потока** — идентификатор из ключа (исключения — внешний идентификатор, ниже, и
ключ из ПДн: `23-personal-data.md`, «Идентификатор субъекта»):
Prim `use Core.Prim.UUID, version: 5` (`deps/core/docs/rules/11-domain.md`, «Типизированные
обёртки»; схема id — `deps/core/docs/adr/0017-stream-id-from-key.md`).

- Namespace UUIDv5 — один на приложение и неизменяемый: другая константа переименовала бы потоки
  всех таких агрегатов. `namespace:` MUST браться из одной публичной функции модуля приложения
  (`Project.Infra.StreamID.namespace()`, имя — на выбор приложения); литерал в Prim MUST NOT.
- `scope:` — область ключа — MUST быть у каждого идентификатора из ключа и неизменяема, как тип
  агрегата. Идентификатор, общий у нескольких агрегатов, — одна область.
- Конструктор MUST лежать в Prim идентификатора агрегата (`<Aggregate>.ID.from_<key>` любой
  арности, тело зовёт приватный `from_key/1`), а не в usecase: id вычисляется в нескольких местах,
  а правило одно. Части ключа в строки переводит `from_<key>`.
- Команда-создание такого агрегата идемпотентна: `decide` на `version: nil` отдаёт событие
  заведения, на непустом потоке — обновление либо прежний доменный отказ.

```elixir
# плохо — id генерируется, а уникальность держит индекс таблицы проекции: clear/0 его переживёт
id = Agg.ID.new()

# хорошо — id потока вычислим из ключа, индекс не нужен
id = Agg.ID.from_external(source.external_id)
```

```elixir
# плохо — литерал namespace в Prim: опечатка в одном из них молча переименует потоки
use Core.Prim.UUID,
  name: first_line(@moduledoc),
  version: 5,
  namespace: "1b0f8f5e-8a54-4a7c-9a2b-3f6d2c8e5a11",
  scope: "agg_member"

# хорошо — namespace из одной функции приложения, составной ключ — списком строк
use Core.Prim.UUID,
  name: first_line(@moduledoc),
  version: 5,
  namespace: Project.Infra.StreamID.namespace(),
  scope: "agg_member"

def from_member(%Agg.ID{} = agg_id, %Actor.ID{} = actor_id),
  do: from_key([Agg.ID.value(agg_id), Actor.ID.value(actor_id)])
```

Ключ, который сам UUID внешнего источника, уникальный на все виды агрегатов, грузящиеся из этого
источника, MAY задавать id потока как есть — внешний идентификатор: Prim
`use Core.Prim.UUID, version: :external`, `new/0` у него нет. UUID, уникальный лишь в пределах
вида, склеит потоки двух видов — ему нужен идентификатор из ключа. Решение —
`deps/core/docs/adr/0036-stream-id-external-uuid.md`.

```elixir
# плохо — UUID источника под генерирующей версией: new/0 выпустит id в обход источника
use Core.Prim.UUID,
  name: first_line(@moduledoc),
  version: 1,
  check_version: false

# хорошо — внешний идентификатор: new/0 нет, разбор принимает UUID любой версии
use Core.Prim.UUID,
  name: first_line(@moduledoc),
  version: :external
```

Изменяемый ключ (логин, название роли) id потока не задаёт: id постоянен, а ключ меняется событием.
Его уникальность MUST держать резерв ключа — модуль `<Aggregate>.<Name>Key`
(`<aggregate>/<name>_key.ex`, `use Core.Es.KeyReservation`) в `key_reservations:`
репозитория агрегата (`deps/core/docs/rules/13-repos.md`, «Резервы ключей»; решение —
`deps/core/docs/adr/0018-mutable-key-reservation.md`).

- Модуль ключа MUST называть агрегат-владелец опцией `aggregate:` и стоять в `key_reservations:`
  репозитория этого агрегата: ключ чужого агрегата там — `CompileError`.
- Событие, которое занимает ключ, MUST нести ключ в нагрузке: `reservation/1` видит только
  событие. Восстановление после удаления тоже кладёт ключ в нагрузку.
- `reservation/1` MUST иметь clause на каждое событие агрегата, catch-all MUST NOT: новое событие,
  меняющее ключ, прошло бы как `:keep`. Событие без clause — предупреждение на строке `use` модуля
  ключа.
- Каноническая форма ключа MUST задаваться только `to_key/1`: ключи сравниваются побайтно, и
  нормализация (регистр, пробелы) в usecase или в базе разойдётся с `find/2`. Правка `to_key/1`
  или `scope:` после первого релиза приложения — миграция строк `es_key_reservations`.
- Составной ключ MUST отдаваться списком строк, склейка частей MUST NOT: `["x:y", "z"]` и
  `["x", "y:z"]` склеиваются в один ключ.
- Набор ключей одной области у агрегата не выражается: у агрегата в области один ключ, и набор
  моделируется агрегатом на элемент с идентификатором из ключа.
- `code:` модуля ключа — код каталога агрегата (`12-errors.md`, «Каталоги агрегатов»).
- Ключ из ПДн — модуль `personal: true` (`deps/core/docs/rules/13-repos.md`, «Резервы ключей»).
  Флаг MUST ставиться только на область без записанных резервов: строки, записанные открытыми,
  `find/2` с флагом не находит, и дубли прежних ключей проходят молча. Перевод существующей
  области — новая `scope:` с `personal: true` и перевод приложения.
- `key_reservations:` у агрегата с историей MUST выходить вместе с миграцией, которая заполняет
  резервы существующих потоков в форме `to_key/1`, до первой записи нового кода: без неё дубли
  прежних ключей проходят молча. До первого релиза приложения — без неё (`00-index.md`,
  «Первый релиз»).

```elixir
# плохо — catch-all: новое событие, меняющее логин, резерв не перенесёт
def reservation(%Event.Created{payload: payload}), do: {:reserve, payload.login}
def reservation(_event), do: :keep

# хорошо — clause на каждое событие, каноническая форма — в to_key/1
def reservation(%Event.Created{payload: payload}), do: {:reserve, payload.login}
def reservation(%Event.LoginChanged{payload: payload}), do: {:reserve, payload.login}
def reservation(%Event.Blocked{}), do: :keep
def reservation(%Event.Deleted{}), do: :release

def to_key(%Agg.Login{} = login), do: String.downcase(Agg.Login.value(login))
```

```elixir
# плохо — склейка частей: раздел "x:y" с кодом "z" и раздел "x" с кодом "y:z" дают один ключ
def to_key(%Agg.Code{} = code), do: "#{Agg.Code.section(code)}:#{Agg.Code.value(code)}"

# хорошо — части списком
def to_key(%Agg.Code{} = code), do: [Agg.Code.section(code), Agg.Code.value(code)]
```

```elixir
# плохо — заполнение резервов не в форме to_key/1: find/2 прежних логинов не найдёт
execute """
INSERT INTO es_key_reservations (scope, key, aggregate_id)
SELECT 'agg.login', ARRAY[login], id FROM agg_logins
"""

# хорошо — форма ключа та же, что у to_key/1
execute """
INSERT INTO es_key_reservations (scope, key, aggregate_id)
SELECT 'agg.login', ARRAY[lower(login)], id FROM agg_logins
"""
```

## Страница потока

История агрегата на экране — страница его потока (`@repo.page_stream(id, limit, offset, context)`
у репозитория агрегата), а не таблица read-модели. Читающий usecase MUST до чтения проверить права
и существование агрегата (`deps/core/docs/rules/13-repos.md`, «Страница потока»): сам
`page_stream` доступ не проверяет и на пустом потоке отдаёт страницу с `total: 0`.

Существование проверяется тем источником, который для этого агрегата авторитетен: read-модель —
если она есть и заполнена, соседний агрегат — если строка целевого заводится позже
(роли выдаются не при заведении пользователя). Выбор MUST быть записан рядом: проверка по
отстающей проекции даёт `:not_found` на только что созданный агрегат.

Приложение, отдающее сведения событий (`11-domain.md`, «Подписи»), MUST
отдавать со страницей событий словарь ссылок, и собирает его тот же usecase — одним вызовом
`Core.Labels.Refs.get/2` от страницы после проверки прав. Сборка словаря в контроллере или
презентере MUST NOT: контекст и резолверы — в домене. Резолвер и правило одного запроса на пачку —
`11-domain.md`, «Резолвер подписей»; имя по id на событие MUST NOT — запрос на каждую строку
страницы (`deps/core/docs/rules/11-domain.md`, «Словарь ссылок»).

```elixir
def history(id, limit, offset, %Context{} = context) do
  with :ok <- check_access(~w(read)a, context),
       {:ok, page} <- @repo.page_stream(id, limit, offset, context),
       {:ok, refs} <- Core.Labels.Refs.get(page, context),
       do: {:ok, {page, refs}}
end
```

## Проекции read-модели

Таблицы, которые читают ReadRepo event-sourced агрегатов, пишут проекции
(`deps/core/docs/rules/22-projections.md`). Раскладка в приложении:

- проекция MUST быть одна на read-модель — `<ReadModel>.Projection` в её каталоге («Read-модель»),
  `name:` — `deps/core/docs/rules/22-projections.md`, «Объявление». Одна проекция на контекст
  MUST NOT: подъём её `version:` пересобирал бы таблицы всех read-моделей контекста. На время
  перехода на новую проекцию
  (`deps/core/docs/rules/22-projections.md`, «Новая проекция») вторая проекция лежит в том же
  каталоге;
- проекция MUST писать свои таблицы сама — приватной функцией на событие под клаузой `project/1`.
  Отдельный модуль записи (`<Aggregate>.ReadRepo.Pg.Projector`) MUST NOT: у таблицы один хозяин и
  один модуль, и из `project/1` видно, какое событие что пишет;
- таблица сохраняет форму, которую читает ReadRepo: даты и авторов строка берёт из `at` / `by`
  события, `version` — из его версии;
- внешние ключи на таблицы проекций и между ними MUST NOT: их ломает `clear/0` пересборки.
  Существование цели проверяет usecase («Event-sourced агрегат»);
- проекция не принимает доменных решений, не вызывает usecases и не делает внешних эффектов;
  вычисление и копирование полей read-модели — часть записи её таблиц. Правило, влияющее на
  будущие команды, живёт в агрегате или доменном сервисе;
- проекция регистрируется в общем списке приложения (`17-otp-concurrency.md`).

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `projection-layout`: модуль
с `use Core.Es.Projection` — `Project.Domain.<BC>.<ReadModel>.Projection` (или
`ProjectionV<N>`) ровно в каталоге read-модели; модуль `*.Projector` под `ReadRepo` — MUST NOT
(слово `Projector` вне `ReadRepo` бывает доменным и не проверяется). Отступление — маркер и строка
`DEBT.md` (`10-architecture.md`, «Отступление»).

```elixir
# плохо — одна проекция на контекст, строки пишет проектор под ReadRepo
defmodule Project.Domain.<BC>.Projection do
  def project(%Agg.Event.Completed{} = event),
    do: Agg.ReadRepo.Pg.Projector.completed(event)
end

# хорошо — проекция read-модели в её каталоге пишет свою таблицу сама
defmodule Project.Domain.<BC>.<Aggregate>.Projection do
  use Core.Es.Projection,
    name: "<aggregate>",
    events: [Agg.Event.Opened, Agg.Event.Completed]

  @impl true
  def project(%Agg.Event.Opened{} = event), do: insert_row(event)
  def project(%Agg.Event.Completed{} = event), do: complete_row(event)

  @impl true
  def clear do
    {_count, nil} = DAO.delete_all(Agg.Schema)
    :ok
  end
end
```

## View

Поля View, Prim в декларации, `version`, запрет View в write-пути и jsonb на read-пути —
`deps/core/docs/rules/13-repos.md`, «View (read-модель)».

- Секрет во View MUST NOT: значение заменяется признаком «задано» там, где собирается форма.
- Форма дочерней сущности агрегата (`Order.Line` в `Order.View`) объявляется `forms: [line: ...]`
  и полем `[form: :line]` / `[list: [form: :line]]` / `[set: [form: :line]]` / `[map: ...]`: это
  не отдельный `View`, форму дампит кодек родительского `View`. `view:` — ссылка на осознанно
  переиспользуемый отдельный `View`; `jsonb:` — непрозрачная нагрузка со своей спекой.
- Схема и `View` независимы: форма описывает внешний JSON, схема — строки таблиц. Дочерняя
  сущность в jsonb-колонке родителя отдельной схемы не имеет; нормализованные таблицы детей
  используют `<Aggregate>.<Child>.Schema`. Отдельная read-модель списка дочерних сущностей имеет
  свой `View` и схему.
- jsonb-поле View ссылается на тип плагина — `jsonb: Type`, если у формы есть тип (тип по полям,
  вариант, семейство, ручной тип с колбэком `redump_spec/1`), а не на функцию-обёртку спеки
  `jsonb: {Mod, :fun}`; `{Mod, :fun}` — для словаря, варианта, который выбирает родитель, и тега вне
  jsonb (`deps/core/docs/rules/13-repos.md`, «jsonb-нагрузка на read-пути»).
- jsonb без форматируемых Prim — `type: :map`, а не функция с пустой спекой `{:map, %{}}`
  (`deps/core/docs/rules/13-repos.md`, «jsonb-нагрузка на read-пути»).
- Строка списка MAY отдавать сокращённое представление строки вместо полного View, если карточка
  несёт то, что строке не нужно (дочерние коллекции, тяжёлый jsonb). Поля сокращённого
  представления — подмножество полей View с теми же именами, коллекция заменяется счётчиком;
  полей, которых во View нет, MUST NOT.

## Specs

`Specs` — фрагменты запросов над схемой таблицы (`deps/core/docs/rules/13-repos.md`, «Specs»).
Канонические `Specs` MUST лежать в корне владельца таблицы: `<Aggregate>.Specs` у state-stored
агрегата или `<ReadModel>.Specs` (`specs.ex`) у read-модели. Они содержат `base_query`, общие
предикаты, фильтры и ACL, которые write-репозиторий и несколько `ReadRepo` композируют
(`dynamic(^a() and ^b())`), а не копируют. `Specs` строится над одной конкретной схемой своей
таблицы/read-модели; у другой схемы, таблицы, read-модели или контекста — свои `Specs`.
`Repo.Pg.Specs` (`repo/pg/specs.ex`) допустимы только для реального write-отличия запроса;
локальные `Specs` `ReadRepo` — `read_repo/pg/specs.ex` (у `<purpose>` — в его подкаталоге):
только уникальные для него фильтры, сортировки, `select` или `Specs` узкой схемы; идентичный
предикат, `base_query` или `default/1` ACL в них MUST NOT. У event-sourced агрегата write-Specs
нет — строки состояния нет, и `Specs` есть только у read-пути. Кеширующий фасад `.Cached` своих
`Specs` и схемы не имеет: он делегирует в `.Pg` и запросов не собирает (`16-caching.md`).

- Общие фрагменты таблицы MUST жить в корневых `<Aggregate>.Specs`/`<ReadModel>.Specs`, а не
  копироваться: копия разошлась бы с оригиналом на первой же правке ACL. Write-репозиторий
  композирует корневые предикаты и ACL сам; копии в `Repo.Pg.Specs` MUST NOT, а зависимость
  write-репозитория на статический `<Aggregate>.Specs` не является зависимостью на `ReadRepo`.
- Value-фильтр `Specs` MUST принимать доменное значение поля, не wire: дамп делает `Specs` и в
  общих фрагментах, и на read-пути, хотя View отдаёт примитивные значения; виды значений, `nil` и
  запрет raw-фрагментов — `deps/core/docs/rules/13-repos.md`, «Specs». Существующие `Specs` и их
  call sites MUST быть переведены на доменные значения — массовая миграция обязательна.
- ACL-фильтр актора объявляется `default/1` в `Specs` **его** подкаталога и композирует общие
  фрагменты канонических `Specs` таблицы; копия общего `default/1` MUST NOT. Локальной
  `default_filters/1` в самом репозитории быть не должно — иначе репозиторий записи и ReadRepo
  актора разъедутся по ACL.
- Пустая выборка под ACL-фильтром MUST давать `:not_found`, а не отказ по правам: клиенту не
  сообщается, существует ли чужая запись (negative-тест —
  `deps/core/docs/rules/19-testing.md`, «ACL»).

## `constraint_errors`

Каждый write-репозиторий MUST декларировать `constraint_errors` на все свои ограничения:
незамапленный constraint приходит наверх как `%Error{kind: :app, ns: :repo, code:
:write_failed}` — прикладная ошибка вместо доменной, то есть 500 вместо внятного ответа.

- Соответствие поля `*_constraint` в `changeset/2` и составной unique-индекс —
  `deps/core/docs/rules/13-repos.md`, «Generic `use Core.Repo.Pg`».
- Дочерняя таблица объявляет свои ограничения внутри своей записи `children:`: имя constraint
  принадлежит той таблице, где он объявлен.
- Коды берутся из каталога агрегата (`12-errors.md`), не выдумываются на месте.

Проверяется: ратчет `constraint_errors` — `use Core.Repo.ConstraintErrorsCase` (`19-testing.md`).

## DI

Конвенция `<Behaviour>.Pg`, резолв через `Core.Config.repo!/1` с литералом модуля и ключ только
на подмену — `deps/core/docs/rules/13-repos.md`, «DI».

- Подмена, ради которой приложение заводит ключ, — кеш-фасад (`16-caching.md`) и тестовый
  дублёр внешней системы. Ключ, повторяющий конвенцию, — лишний источник истины.
- Инфраструктурный шов, который репозиторием не является (объектное хранилище, каталог
  пользователей), резолвится обычным `compile_env` и этим правилом не связан. Исключение — порт,
  чью реализацию держит зависящий от него контекст: его ключ читается в рантайме
  (`10-architecture.md`, «Проверка доступа»).

Проверяется: `elixir deps/core/scripts/boundary_lint.exs --consumer lib test`.

## Наименование

| Concern | Convention |
|---|---|
| Таблица | множественное число в snake_case: `<entities>`, `<entity>_<children>` |
| PK / FK | `:binary_id`; идентификаторы — строки UUID через `InCodec.dump/1` |
| Soft delete | `deleted_at` / `deleted_by_id` + фрагмент `not_deleted` в `Specs` |
| Каноническая схема | `<Aggregate>.Schema` / `<ReadModel>.Schema` в корне владельца таблицы — общая для write и read при совпадении формы строки; дочерняя `<Aggregate>.<Child>.Schema` в `<aggregate>/<child>/schema.ex` |
| Узкая read-схема | `<ReadModel>.ReadRepo.Pg.Schema` (у `<purpose>` — `<ReadModel>.<Purpose>.ReadRepo.Pg.Schema`) только при поднаборе, другой форме/маппинге или независимости |
| Specs | корневые `<Aggregate>.Specs` / `<ReadModel>.Specs` — общие для write и read; `<Aggregate>.Repo.Pg.Specs` — только реальное write-отличие; локальные `<ReadModel>.ReadRepo.Pg.Specs` (у `<purpose>` — `<ReadModel>.<Purpose>.ReadRepo.Pg.Specs`) — уникальные фильтры/сортировки/`select` или узкая схема |
| Таблицы event sourcing | `es_events`, `es_snapshots`, `es_checkpoints` — колонки задаёт `Core.Es.Migration`, `es_key_reservations` — `Core.Es.KeyReservation.Migration`; своих у приложения нет (`18-migrations.md`) |

## Связанные правила

- Архитектура и usecases — `10-architecture.md`
- Агрегаты, Prim и Codec — `11-domain.md`
- Коды ошибок репозиториев — `12-errors.md`
- Запись событий и outbox — `14-events-outbox.md`
- Представления на границе и ожидание проекции — `15-web-api.md`
- Кеш поверх read-репозитория — `16-caching.md`
- Дерево проекций и процессов агрегата — `17-otp-concurrency.md`
- Миграции таблиц — `18-migrations.md`
- Тесты репозиториев, агрегатов и проекций — `19-testing.md`
- Контракт проекций — `deps/core/docs/rules/22-projections.md`
