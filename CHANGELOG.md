# Changelog

## Не выпущено

### Ломающие изменения контракта

- **`type: :map` без `personal:` в Codec-плагине по полям — непрозрачный wire-контейнер.**
  Загрузка отдаёт его значение как есть и не разбирает маркер `{"$pd": …}`: `Core.Outbox.Record`
  с зашифрованными ПДн в `payload` грузится обычным фасадом без обёртки поверх него. Было: такой
  `load` падал `:sealed_personal_value`; стало: значение проходит как есть. `personal: false`,
  поля с ПДн-планом и нагрузка события по-прежнему отвергают маркер. Правка потребителя: обёртки
  над `Core.Outbox.Record` можно убрать; нормы — `docs/rules/11-domain.md`, «Плагин по полям»;
  `docs/rules/23-personal-data.md`, «Уничтоженное ПДн-значение».

- **Техническое состояние — в каталоге владельца жизненного цикла.** Техническое состояние без
  версии и событий (сессии, журнал прогонов, слот взаимоисключения) по-прежнему не агрегат, но его
  место задаёт владелец жизненного цикла: если состояние создают, читают или снимают решения
  агрегата контекста, оно MUST лежать в каталоге этого агрегата `<bc>/<aggregate>/<state>/`
  (`<Aggregate>.<State>.*`), у нескольких равноправных агрегатов — в каталоге уровня контекста
  `<bc>/<state>/` (`<BC>.<State>.*`); снятие идёт в транзакции команды агрегата колбэком
  `<Aggregate>.Process.execute`, а не реакцией на событие. В подсистеме `Project.<Subsystem>`
  остаётся состояние, жизненный цикл которого модель контекста не задаёт (журнал прогонов, слот
  взаимоисключения, сессии внешнего провайдера). Причина: прежнее правило отправляло сессии в
  подсистему, а подсистема, читающая контекст и им же зовомая, — цикл зависимостей; у потребителя
  сессии учётной записи с отзывом в транзакции блокировки давали запись в `DEBT.md`. Правка
  потребителя: было — `Project.Domain.<BC>.Session.*` в `<bc>/session/` (или подсистема с записью
  `DEBT.md`); стало — `Project.Domain.<BC>.<Aggregate>.Session.*` в `<bc>/<aggregate>/session/`
  (у нескольких владельцев — `Project.Domain.<BC>.<State>.*` в `<bc>/<state>/`), вызовы
  `Session.Client.Usecases` → `<Aggregate>.Session.Client.Usecases`. Нормы —
  `docs/rules/app/10-architecture.md`, «Состав контекста»;
  `docs/rules/app/17-otp-concurrency.md`, «Место компонента»; `docs/rules/app/16-caching.md`;
  `docs/rules/app/11-domain.md`, «Context»; решение — ADR-0127.

- **Задача Oban — `<Aggregate>.Jobs.<Name>` в `jobs/`.** Модуль задачи MUST лежать у исполнителя в
  `<bc>/<aggregate>/jobs/<name>.ex` (`Project.Domain.<BC>.<Aggregate>.Jobs.<Name>`), у операции над
  равноправными агрегатами — в `<bc>/<operation>/jobs/<name>.ex`
  (`Project.Domain.<BC>.<Operation>.Jobs.<Name>`). `enqueue/N` остаётся публичной функцией задачи,
  `perform/1` десериализует аргументы и вызывает usecase исполнителя. Правка потребителя: было
  `Project.Domain.<BC>.<Aggregate>.<Name>` в `<bc>/<aggregate>/<name>.ex`; стало
  `Project.Domain.<BC>.<Aggregate>.Jobs.<Name>` в `<bc>/<aggregate>/jobs/<name>.ex` (у операции —
  `<BC>.<Operation>.Jobs.<Name>` в `<bc>/<operation>/jobs/<name>.ex`). Нормы —
  `docs/rules/app/10-architecture.md`, «Состав контекста»;
  `docs/rules/app/17-otp-concurrency.md`, «Место компонента», «Фоновые задания».

- **`Specs` принимает доменные значения и дампит их сам.** Value-фильтр `Specs` принимает
  доменное значение поля (`Prim`, включая `Prim.Compose`, `Enum`, значение `type:`, коллекции —
  доменными элементами и ключами/значениями) и дампит его внутри: `InCodec.dump/1` для `Prim`,
  `<Enum>.dump/1` для `Enum`, `type:` — как есть, коллекции — поэлементно. Wire-значение в `Specs`
  не передаётся, публичных raw-фрагментов нет: вызывающий с wire-значением строит `Prim` на своей
  границе, тесты передают доменные значения; общего хелпера дампа в `Core` не заводится. Публичные
  методы `Repo` и `ReadRepo` тоже принимают доменные значения; `base_query/0`, `not_deleted/1` и
  ACL-фрагменты над `%Context{}` не меняются. Равенство по необязательному полю принимает `nil` и
  строит `is_nil/1`; `nil` никогда не значит «нет фильтра», у обязательного поля это
  `FunctionClauseError`, предикаты кроме равенства `nil` не принимают; «нет фильтра» — фрагмент не
  добавляется, наличие фильтра — отдельный признак вызывающего. Причина: wire-форма колонки —
  деталь `Schema`, и дамп в одном месте не даёт call site выбрать не тот способ (`Prim` против
  `Enum`) или спутать отсутствие фильтра с `IS NULL`. Массовая миграция всех существующих `Specs`
  и их call sites обязательна; норма — `docs/rules/13-repos.md`, «Specs»;
  `docs/rules/app/13-repos.md`, «Specs». Правка потребителя:
  - было: `Specs.by_name(InCodec.dump(name))`, `Specs.by_status(Status.dump(status))`,
    `Repo.Pg.page_by(@pg, Specs.by_title(InCodec.dump(title)), …)`;
  - стало: `Specs.by_name(name)`, `Specs.by_status(status)`,
    `Repo.Pg.page_by(@pg, Specs.by_title(title), …)`, для необязательного поля — отдельный клоз
    с `is_nil/1`.

- **Примитивы владельца — в `<owner>/__prims__.ex`, адресация через владельца.** Prim, Enum и
  доменные struct'ы значения больше не лежат по умолчанию в файле владельца или отдельными
  файлами: владелец примитивов читается по каталогу, а не по разнесённым файлам. Файл начинается
  с `alias <Owner>` (полное имя), модули — верхнеуровневые `defmodule <Owner>.<Prim>`, имя в
  иерархии владельца не меняется. В модуле владельца — `alias __MODULE__` и `<Owner>.<Prim>`, в
  `__prims__.ex` и вне владельца — через alias владельца или полный путь; прямой alias на примитив
  MUST NOT. Отдельный `<owner>/<prim>.ex` остаётся для значения, нужного вне владельца, или при
  цикле компиляции; правило действует для любого владельца примитивов, кроме служебных контейнеров
  строк. Норма — `docs/rules/app/11-domain.md`, «Prim и Enum»; `docs/rules/app/20-agreements.md`,
  «Алиасы приложения»; решение — ADR-0122. Правка потребителя:
  - было: `defmodule` примитива вложен в файл владельца или вынесен в `<owner>/<prim>.ex`;
  - стало: те же модули `<Owner>.<Prim>` — в `<owner>/__prims__.ex`, обращение — через владельца.

- **Имена: акронимы `ID`, `GUID`, `UUID` в PascalCase — заглавными целиком.** Форма `*Id` в имени
  модуля или типа MUST NOT: иначе имена расходятся между `ID` и `Id`, а поиск модуля и типа по
  имени перестаёт быть однозначным. `Id` остаётся допустимым вне PascalCase — в camelCase-ключах
  wire (`Core.Web.Keys.camelize/1` от snake_case) и именах источника внешнего контракта; чужие
  модули не переименовываются. Норма — `docs/rules/app/20-agreements.md`, «Имена». Правка
  потребителя:
  - было: `Order.Id`, `@type t :: %__MODULE__{id: Order.Id.t()}`;
  - стало: `Order.ID`, `@type t :: %__MODULE__{id: Order.ID.t()}`.

- **Возврат значения `Core.Result`: литералы и многострочные цепочки — `Result.ok()`, собранный
  struct — `Struct.validate()`.** Значение успеха, записанное литералом структуры, карты или
  ключевого списка либо многострочным вызовом или цепочкой, MUST возвращаться пайплайном
  `value |> Result.ok()`, а не обёрткой `{:ok, value}`: большие литералы и цепочки не прячутся в
  обёртке и не теряются в отступах. Простые значения (переменная, атом, `nil`, однострочный список
  без ключей, вызов), разборы (`with`, `case`), `@spec` и `@type` остаются в `{:ok, ...}`.
  Собранный struct валидируется `value |> Struct.validate()` (без алиаса —
  `Core.Struct.validate/1`); литерал аргументом `Struct.validate(%Struct{})` и обёртка
  `with ... end |> Result.ok()` запрещены — провал `with` уже вернул `{:error, reason}`, и
  `Result.ok/1` завернул бы его в `{:ok, {:error, reason}}`. Норма —
  `docs/rules/app/20-agreements.md`, «Возврат значения». Правка потребителя:
  - было: `{:ok, %Order{...}}` и `Struct.validate(%Order{...})`;
  - стало: `%Order{...} |> Result.ok()` и `%Order{...} |> Struct.validate()`.

- **`as:` в алиасах — только у профилей Codec; штатная `Readability.AliasAs` включается с
  `ignore:`.** Алиас-переименование скрывает настоящее имя модуля, поэтому `as:` вне Codec MUST
  NOT: конфликт имён разводится алиасом родителя/владельца или полным путём, правило действует и
  на тесты. Профили Codec (`InCodec`, `OutCodec`, `PrimInCodec` при наличии) остаются единственным
  местом с `as:`. В `.credo.exs` потребителя `Readability.AliasAs` переносится во включённые с
  `ignore:` ровно существующих модулей профилей Codec; собственный линтер MUST NOT заводиться.
  Норма — `docs/rules/app/20-agreements.md`, «Алиасы приложения», «Настройки Credo». Правка
  потребителя:
  - было: `alias Core.Outbox.Supervisor, as: OutboxSupervisor`; `Readability.AliasAs` отключён;
  - стало: `alias Core.Outbox` и `{Outbox.Supervisor, opts}` (или полный путь); в `enabled:`
    конфига — `{Readability.AliasAs, [ignore: ["Project.Codec.Internal", ...]]}`.

- **Норма оформления: вложенный `with`.** `docs/rules/20-agreements.md`, «Стиль кодирования»:
  `with` в теле `do` другого `with` — MUST NOT: один разбор читается одной цепочкой.
  Промежуточный шаг MAY быть `=`-клозой того же `with`; если свести к одной цепочке не выходит —
  это сигнал к рефакторингу, вложенный разбор SHOULD выноситься в отдельную функцию. Правка
  потребителя: было `with …, do: (with …, do: …)` → стало одной цепочкой с `=`-клаузой для
  промежуточного значения либо `defp` для вложенного разбора.

- **Чтение read-модели — публичный `ReadRepo`; `Query` удалён, `Resolver` подписей — модуль
  владельца, схема и `Specs` принадлежат таблице.** `ReadRepo` — единственный контракт
  чтения read-модели: свои usecases читают его напрямую, другой контекст — публичную роль
  `ReadRepo` через `Core.Config.repo!(ReadRepo)` с литералом модуля, а доступ проверяет usecase
  вызывающего. `Repo` (запись) остаётся приватным всегда. Контекст делает `ReadRepo` публичной
  ролью, только когда его читает другой контекст (списка `exports` больше нет — публичность держат
  роли и ревью, ADR-0124); публичный `ReadRepo` не несёт декларации `use Project.Authz` и
  `check_access`, его `View` MUST NOT содержать поля, доступ к которым решает право пользователя,
  а точки входа на него не ссылаются — это норма ревью, автоматической проверки `entry-read` нет.
  У read-модели MAY быть несколько `ReadRepo` по назначению: `<ReadModel>.<Purpose>.ReadRepo` в
  `<purpose>/` со своим узким `<ReadModel>.<Purpose>.View`; `ReadRepo` MUST NOT вызывать или
  делегировать чтение другому `ReadRepo` — его `.Pg` сам выполняет запрос через `DAO`/`Repo.Pg` и
  свои или общие `Specs`. Схема и `Specs` принадлежат таблице: одна таблица и одна форма строки —
  одна каноническая `<Aggregate>.Schema` / `<ReadModel>.Schema` в корне владельца таблицы. У
  state-stored агрегата она содержит `schema`, `changeset/2`, `to_entity/1`, `to_model/1` и
  `use Core.Repo.Pg.Schema, entity: ..., id: ...`, и её используют write `Repo.Pg` и обычный
  `ReadRepo`; отдельная идентичная `Repo.Pg.Schema` MUST NOT. `to_view/1` остаётся у
  `ReadRepo.Pg` и передаётся `use Core.Repo.Pg` опцией `to_view:` вместе с `to_id:` (захват
  `dump_id/1` из `.Pg` или общий дамп на схеме). Read-модель event-sourced агрегата или проекции
  без state-stored write-репозитория — обычный `Ecto.Schema` без write-API; узкая read-only
  `<ReadModel>.ReadRepo.Pg.Schema` MAY объявлять `to_view/1` и использовать
  `use Core.Repo.Pg.Schema, view:`. Общие `<Aggregate>.Specs` / `<ReadModel>.Specs` (`specs.ex`,
  `base_query`, предикаты, фильтры и ACL) используются write-репозиторием и несколькими
  `ReadRepo`; `Repo.Pg.Specs` допустимы только для реального write-отличия, локальные `Specs`
  `ReadRepo` (`read_repo/pg/specs.ex`, у `<purpose>` — в подкаталоге) — только для поднабора
  колонок, другой формы строки/маппинга, независимости от полной read-модели или уникальных
  фильтров, сортировок и `select`; одинаковый предикат, `base_query` и `default/1` ACL MUST NOT
  копироваться. Общие схема и `Specs` — статические модули, не вызов другого `ReadRepo`;
  зависимость write на статический `<Aggregate>.Specs` не является зависимостью на `ReadRepo`.
  Исключения сохранены: `.Cached` (фасад без своих `Specs` и схемы),
  read-модель без таблицы, состояние на версии (`Core.Es.Aggregate.ReadRepo`/`.Pg`), ручной
  `ReadRepo`, вложенная read-only схема таблиц своего контекста (ассоциация на `<Other>.Schema` и
  статический `to_view/1` того `ReadRepo` — его `.Pg` или узкой схемы — не вызов другого
  `ReadRepo`). Резолвер подписей — обычный модуль владельца записи с
  `@behaviour Core.Labels.Resolver` (`<Aggregate>.Resolver` или `<ReadModel>.Resolver`, при
  нескольких — по назначению); `resolver:` у `Core.Labels.ID` называет его, а не behaviour
  `ReadRepo`. Резолвер MAY быть тонким фасадом над `ReadRepo` своего контекста (экспортированным,
  если его читает и другой контекст): берёт его через `Core.Config.repo!(ReadRepo)` и делегирует
  `get_names/2` (или отображает узкий `View` в
  `Core.Labels.Refs.t()`), делает один вызов `ReadRepo` на пачку `ids`, отвечает за правило
  `nil`/отсутствующего id, не несёт проверку доступа, не является публичной ролью и не вызывается
  точками входа; `wait:` у `get_names/2` нет — свежесть и кеш определяют контракт `ReadRepo` и
  резолвера. `Core.Labels` и `Core.Config` не изменены. Причина: `Query` дублировал `ReadRepo` и
  заставлял оборачивать единственный контракт чтения для другого контекста, а схема/`Specs` у
  одного `ReadRepo` вынуждала копировать форму строки и ACL. Нормы —
  `docs/rules/app/10-architecture.md`, «Usecases», «Проверка доступа»;
  `docs/rules/app/13-repos.md`, «Read-модель», «Specs»; `docs/rules/app/11-domain.md`,
  «Резолвер подписей»; `docs/rules/22-projections.md`, «Read-after-write»; `CONTEXT.md`, «ReadRepo»,
  «Резолвер подписей»; решение — ADR-0123 и ADR-0125. Правка потребителя:
  - было: `Project.Domain.<BC>.<Aggregate>.Query` / `<ReadModel>.Query` — отдельный слой чтения без
    проверки доступа (или обёртка над приватным `ReadRepo`), в `exports` только `Query`; корневая
    read-`Schema` и идентичная `Repo.Pg.Schema` у state-stored агрегата, скопированные read/write
    `Specs` с копиями `base_query`, предикатов и ACL, свой `read_repo/pg/specs.ex` у каждого
    `ReadRepo`; `resolver:` называл `Query`;
  - стало: `Project.Domain.<BC>.<ReadModel>.ReadRepo` — единственный контракт чтения, публичная
    роль по конвенции, когда его читает другой контекст; вызывающий usecase резолвит его
    `@read_repo Core.Config.repo!(ReadRepo)` (с `require Core.Config`), свои usecases зовут
    `ReadRepo` напрямую; `Query` удалить, вызовы перевести на `ReadRepo` или экспортированный
    usecase владельца, когда доступ решает право пользователя; при нескольких назначениях завести
    `<ReadModel>.<Purpose>.ReadRepo` и `<ReadModel>.<Purpose>.View` в `<purpose>/`, не делегируя
    между `ReadRepo`; одну каноническую `<Aggregate>.Schema` / `<ReadModel>.Schema` в корне
    владельца таблицы использовать и в `Repo.Pg`, и в `ReadRepo`, а идентичную `Repo.Pg.Schema`
    и копии `Specs` удалить; общие корневые `<Aggregate>.Specs` / `<ReadModel>.Specs` композировать
    в write и read, а вложенные `Repo.Pg.Specs` и `read_repo/pg/specs.ex` оставить только при
    реальном отличии запроса; `resolver:` заменить на обычный модуль
    `<Aggregate>.Resolver` / `<ReadModel>.Resolver` с
    `@behaviour Core.Labels.Resolver`, например `@read_repo Core.Config.repo!(ReadRepo)` и
    `def get_names(ids, context), do: @read_repo.get_names(ids, context)`.

- **`Boundary` удалён из обязательного стека приложения; публичность модулей и направления держат
  роли и ревью.** Почему: `use Boundary` с `deps` и `exports` требовался в каждом корне контекста,
  подсистемы, web, кодека, порта, фабрики, mix-таски и `test/support`, список `exports` доходил до
  десятков модулей, а динамические ссылки он всё равно не видел. Было → стало: удалить зависимость
  `{:boundary, ...}` из `mix.exs` и запись `boundary` из `mix.lock`; убрать компилятор
  `[:boundary]` из `compilers:`; убрать `use Boundary` с `deps:`, `exports:`, `check:`,
  `dirty_xrefs:`, `classify_to:` из `ProjectApp`, `Project.Domain.<BC>`, `Project.Codec`,
  `Project.Infra`, `Project.Authz`, `Project.ContextFactory`, `ProjectWeb`, `ProjectIngest`,
  mix-тасок и тестовой границы `ProjectTest` (модули `ProjectTest.*` остаются в `test/support/` как
  namespace обвязки). Модуль-оглавление `Project.Domain.<BC>` остаётся модулем уровня контекста:
  без `use Boundary`, по-прежнему объявляет `codec_plugins/0`, `authz_ns/0` и карту в `@moduledoc`.
  Публичные роли контекста — usecases, публичный `ReadRepo`, View, ID и значения, ошибки, события и
  семейства, outbox, плагины кодека, `Supervision`, публичные воркеры и telemetry; `Repo`, `.Pg`,
  `Schema`, `Specs`, `Projection`, `Process`, `Outbox.Repo` и `Resolver` подписей — внутренние и
  извне не используются. Точки входа (`ProjectWeb`, `ProjectIngest`, `ProjectApp`, mix-таски)
  ссылаются только на usecases и разрешённые публичные типы, а на `ReadRepo`/`Repo`/`DAO` — MUST
  NOT; цикл между контекстами MUST NOT. `boundary_lint` не расширяется: правил `context-use`,
  `entry-use`, проверки циклов и `entry-read` нет, `entry-query` остаётся как есть и на `ReadRepo`
  не переносится; правило `bc-index` по-прежнему требует оглавление контекста, но больше не требует
  `use Boundary`. Принятая цена: автоматической проверки публичности модулей чужого контекста,
  направлений зависимостей, циклов и ссылок точек входа на `ReadRepo`/`Repo`/`DAO` больше нет;
  статический анализ не видит и динамических ссылок (`Module.concat`, `apply/3`, модуль из
  конфигурации) — `Boundary` их тоже не видел. Удалить Boundary-сценарии и ожидания предупреждений
  `Boundary` из фикстуры сборки. Решение — ADR-0124; нормы —
  `docs/rules/app/10-architecture.md`, «Публичность модулей и границы контекстов»;
  `docs/rules/app/20-agreements.md`, «Граф зависимостей», «Пайплайн проверок»; `CONTEXT.md`,
  «Граница контекста».

### Новое

- **Внешний ввод разбирается в доменные значения на границе.** Сырое значение (HTTP, MQ, БД,
  файл, ответ внешней системы) — не доменное: им оно становится только через конструктор
  доменного типа (`Prim.new/1`, на read-пути — загрузку `Codec`), отказ разбора — доменная
  ошибка. Внешний ввод недоверенный: размер ограничивается до разбора, атомы — только
  существующие, коды `Enum` — точные, `Core.Options` на внешнем вводе MUST NOT использоваться.
  Нормы — `docs/rules/11-domain.md`, «Сырое и доменное значение»;
  `docs/rules/app/10-architecture.md`, «Вход извне»; решение — ADR-0128.

- **Доменный сервис — чистое понятие контекста `<BC>.<Concept>`.** Правило нескольких агрегатов
  или общий расчёт живёт в `<bc>/<concept>/` (`Project.Domain.<BC>.<Concept>`) как чистые функции
  доменных значений и состояний: без I/O, `Context`, `Repo`, `DAO`, `Ecto`, `Oban`, `Logger` и
  конфигурации; результат — доменное значение, решение или `%Error{}` каталога контекста, `@spec` —
  `Result.t(...)` / `Result.unit()`. Правило
  состояния одного агрегата остаётся функцией агрегата. Акторы разделяются usecases и
  `Project.Authz`: все переходы состояния и инварианты одного агрегата принадлежат ему; команда и
  функция перехода называются по доменному переходу, `by` и `at` передаёт usecase, а доменное
  условие по лицу проверяется в агрегате по `by` и полям автора. Нормы —
  `docs/rules/app/10-architecture.md`, «Состав контекста», «Usecases»;
  `docs/rules/app/11-domain.md`, «Агрегаты», «Доменный сервис».

- **Компоненты, подписчики, задачи Oban и проекции отделены от домена.** Компонент, подписчик и
  задача — инфраструктурные адаптеры: транспорт, таймеры, повторы, декодирование, вызов usecase и
  классификация исхода; доменных правил, прямых `Repo`/`ReadRepo`/`DAO` и транзакций в них нет.
  Задача Oban — `<Aggregate>.Jobs.<Name>` у исполнителя; подписчик отображает тег события на
  вызов usecase; проекция пишет только таблицы своей read-модели, не принимает доменных решений,
  не вызывает usecases и не делает внешних эффектов. Процесс компонента называется по роли
  (`Poller`, `Client`, `Cleaner`, `Subscriber`, `Registry`); `<Aggregate>.Process` — процесс
  команд event-sourced агрегата. Нормы — `docs/rules/app/10-architecture.md`, «Роли внутри
  контекста», «Швы: behaviour или прямая реализация»; `docs/rules/app/13-repos.md`, «Проекции
  read-модели»; `docs/rules/app/14-events-outbox.md`, «Подписчики»;
  `docs/rules/app/17-otp-concurrency.md`, «Место компонента», «Фоновые задания».

- **Канонические `Schema` и `Specs` — в корне владельца таблицы; дочерние — рядом с сущностью.**
  Одна таблица и одна форма строки — одна каноническая `<Aggregate>.Schema` / `<ReadModel>.Schema`
  (`schema.ex`) в корне агрегата или read-модели независимо от числа `ReadRepo` и наличия
  проекции; её используют write `Repo.Pg` и `ReadRepo`. Каноническая state-stored схема содержит
  write-API (`changeset/2`, `to_entity`/`to_model`, `use Core.Repo.Pg.Schema, entity:`), read-путь
  его не зовёт; read-модель event-sourced агрегата или проекции без state-stored write-репозитория
  остаётся обычным `Ecto.Schema`. `<Aggregate>.<Child>.Schema` — каноническая схема дочерней
  таблицы в `<aggregate>/<child>/schema.ex` рядом с сущностью, общая для `children:` и чтения;
  `<Aggregate>.Specs` / `<ReadModel>.Specs` (`specs.ex`) — канонические `base_query`, общие
  предикаты, фильтры и ACL в корне владельца таблицы, общие для write и read. `Specs` строится над
  одной конкретной схемой своей таблицы/read-модели; у другой схемы, таблицы, read-модели или
  контекста — свои `Specs`. Узкая read-only схема и локальные `Specs` — только у `ReadRepo.Pg` при
  поднаборе/другой форме строки/маппинге или уникальных фильтрах, сортировках и `select`;
  `Repo.Pg.Specs` — только при реальном write-отличии запроса. Дочерние сущности в `View` — формы
  `forms:` + `form:`/`list: [form: ...]`, без отдельного `View` у сущности; схема и `View`
  независимы. Нормы — `docs/rules/app/13-repos.md`, «Раскладка», «Read-модель», «View», «Specs»,
  «Наименование»; решение — ADR-0125.

- **`boundary_lint --consumer` принимает dunder-файлы `__<name>__.ex`.** Файл с несколькими
  верхнеуровневыми модулями или путём, не равным имени модуля, теперь проходит `module-path` без
  маркера-исключения, если каждый его верхнеуровневый модуль принадлежит каталогу владельца (по
  `Macro.underscore`), а dunder-сегмента в имени модуля нет; вложенный модуль примитива
  верхнеуровневым не считается. Модуль вне каталога владельца и модуль с dunder-именем —
  нарушение `module-path`; обычные файлы по-прежнему требуют один верхнеуровневый модуль по пути.
  Норма — `docs/rules/app/10-architecture.md`, «Раскладка»; решение — ADR-0122. Потребителям с
  `<owner>/__prims__.ex` маркеры `allow module-path` над модулями файла и строка `DEBT.md` о них
  больше не нужны.

- **Prim даты и времени при явном `tz:` не оставляют мёртвой ветки `Core.Config.tz/0`.**
  Макрос `Core.Prim.DateTime` (`now/0`) и `Core.Prim.Date` (`today/0`, `from/1`) при литеральном
  `tz:` подставляет пояс литералом, а без `tz:` — по-прежнему вызывает `Core.Config.tz()` в
  рантайме. Раньше `@tz || Core.Config.tz()` оставлял при явном `tz:` недостижимую ветку, и
  Dialyzer у потребителя сообщал `:guard_fail` в сгенерированном `__prims__.ex`. Правка
  потребителя не требуется: записи `dialyzer.ignore.exs` для этих файлов и `:guard_fail` можно
  удалить.

## 0.19.0

### Ломающие изменения контракта

- **Норма keyword-опций у потребителя — MUST; три проверки в его пайплайне.** Схема опций
  функции была SHOULD, стала MUST для нового и изменяемого кода; остальные владельцы ключей —
  таблица `docs/rules/20-agreements.md`, «Владелец ключей опций», ратчет —
  `docs/rules/app/20-agreements.md`, «Схема опций и ратчет». У потребителя `mix credo --strict`
  проверяет три вещи: свои ключи функции без `@opts_schema` (`CredoChecks.OptsSchema`), опции
  `use`/builder мимо пролога `Core.Helper.Opts` (`CredoChecks.UseOpts`) и `def start_link(opts)`
  без схемы (`CredoChecks.StartLinkOpts`). Существующие нарушения перечисляются `ignore:` у
  каждой проверки; запись без нарушения роняет `credo`, `# credo:disable-for-next-line` для этих
  проверок MUST NOT. Правка потребителя:
  - было: в `.credo.exs` проверки не включены, схема опций — SHOULD;
  - стало: в `enabled:` конфига добавлены `{CredoChecks.OptsSchema, []}`,
    `{CredoChecks.UseOpts, []}`, `{CredoChecks.StartLinkOpts, []}`; у каждой — `ignore:` по
    существующим нарушениям (`"path:fun/arity"`); новый и изменяемый код идёт со схемой.
  `requires:` и шаг `credo` не меняются. Решение — ADR-0119.

- **Имена порта доступа: `user_type:`, `ns:`, `extra_ns:`, `check_access`.** Декларация
  `use Project.Authz` называет тип пользователя `user_type:`, своё пространство — `ns:`,
  дополнительные — `extra_ns:`; `check_user/2,3` → `check_access/2,3`; `authz_namespaces/0` →
  `authz_ns/0` (оглавление и корень), `Project.Authz.namespaces/0` → `Project.Authz.ns/0`, ключ
  конфигурации `namespaces:` → `ns:`. `ns` — сокращение от namespace, смысл задаёт место
  использования (`Authz.ns/0` — реестр пространств, `Authz.Errors.ns/0` — категория ошибок);
  `CONTEXT.md` получил статьи «Пользователь» и «Пространство разрешений» (ADR-0113). Правка
  потребителя:
  - было: `use Project.Authz, account: :client, namespace: :orders, namespaces: [:order_files]`,
    `check_user(~w(read)a, context)`, `def authz_namespaces, do: […]`,
    `config :project, Project.Authz, namespaces: {ProjectApp, :authz_namespaces, []}`;
  - стало: `use Project.Authz, user_type: :client, ns: :orders, extra_ns: [:order_files]`,
    `check_access(~w(read)a, context)`, `def authz_ns, do: […]`,
    `config :project, Project.Authz, ns: {ProjectApp, :authz_ns, []}`.
  Реализация порта и коды отказа не меняются; норма — `docs/rules/app/10-architecture.md`,
  «Проверка доступа».

- **`boundary_lint` проверяет чистоту `Core.Helper`.** Правило `helper-purity` (только режим
  библиотеки, только `lib/core/helper/**`) запрещает ссылки на `Ecto.*`, `Plug.*`, `Phoenix.*`,
  клиентов брокеров и `Cachex`: helper, знающий подсистему, живёт в её namespace
  (`docs/rules/20-agreements.md`, «Владение модулем»; ADR-0112). Код потребителя правило не
  проверяет; правка его кода не требуется.

- **DB-хелперы переезжают в `Core.DAO.*`.** Транзакция, savepoint, advisory-lock и after-commit
  хуки — обвязка `Ecto.Repo` потребителя, то есть `DAO` (`CONTEXT.md`, «Хранение»; ADR-0112).
  Было: `Core.Helper.Transact`, `Core.Helper.AfterCommit`, `Core.Helper.Savepoint`,
  `Core.Helper.Lock` → стало: `Core.DAO.Transact`, `Core.DAO.AfterCommit`, `Core.DAO.Savepoint`,
  `Core.DAO.Lock` с теми же функциями. `Core.Transact` (аннотация `@transact`) и
  `Core.Es.Transact` не меняются.

- **`Core.Helper.Keys` → `Core.Web.Keys`.** Преобразование ключей camelCase ↔ snake_case нужно
  только на границе HTTP, а её namespace — `Core.Web` (ADR-0112). Было:
  `Core.Helper.Keys.camelize/2`, `snakify/2`, `camelize_key/1`, `snakify_key/1` → стало: те же
  функции у `Core.Web.Keys`.

- **Namespace модуля — у владельца контракта; `Core.Mq.Client` → `Core.Helper.OptionalClient`.**
  Норма — `docs/rules/20-agreements.md`, «Владение модулем»: helper, реализующий контракт
  подсистемы, живёт в её namespace, а `Core.Helper` — только helper'ы без внешних библиотек
  (ADR-0112). Проверка optional-зависимости не знает MQ и обслуживает также `:cachex`, поэтому её
  имя больше не называет брокер. Было: `Core.Mq.Client.ensure_available!/1` → стало:
  `Core.Helper.OptionalClient.ensure_available!/1`. `Core.Mq.Stream.ensure_available!/0`,
  `Core.Mq.Kafka.ensure_available!/0` и `Core.Cache.ensure_available!/0` не меняются.

- **Аксессоры ключей Context — `<Owner>.<Ключ>` в `<owner>/__ctx__.ex`.** Модуль с
  `use Core.Context.Accessor` живёт в одном файле `<owner>/__ctx__.ex` в корне каталога владельца
  и называется `<Owner>.<Ключ>`; `ContextKey` в имени и `context_key/<key>.ex` больше нет
  (ADR-0126, заменяет ADR-0111). Файл начинается с `alias <Owner>` (полное имя владельца),
  модули — верхнеуровневые. У библиотеки `Core.Es.ContextKey.{Operation,Session,Basis}` →
  `Core.Es.Event.{Operation,Session,Basis}` в `lib/core/es/event/__ctx__.ex`; штамп
  `Core.Es.Operation.stamp/2`, ключи `:operation_id`, `:session_id`, `:basis_id`, конверт и
  `es_events` не меняются. У приложения `<Aggregate>.CurrentUser` →
  `<Aggregate>.Current` в `<aggregate>/__ctx__.ex` (вызов `User.Current.get(context)`),
  `Project.Auth.CurrentUser` → `Project.Auth.Current` в `lib/project/auth/__ctx__.ex`, прочие
  прикладные ключи — `<Owner>.<Ключ>` в `<owner>/__ctx__.ex`. Правка потребителя:
  - было: `Core.Context.Operation.put/2`, `Core.Context.Session.put/2`,
    `Core.Context.Basis.find/1` → стало: `Core.Es.Event.Operation.put/2`,
    `Core.Es.Event.Session.put/2`, `Core.Es.Event.Basis.find/1`;
  - было: `<Aggregate>.CurrentUser.get(context)` → стало: `<Aggregate>.Current.get(context)`
    (для агрегата `User` — `User.Current.get(context)`);
  - файлы `context_key/<key>.ex` перенести в `<owner>/__ctx__.ex`, ссылки `exports`, фабрики
    контекста и boundary обновить вместе с именем.

  Форму проверяет правило `context-key` в `boundary_lint` (оба режима; только `lib/`):
  `__ctx__.ex` каталога владельца, каталог совпадает с `Macro.underscore` имени, сегмента
  `ContextKey` нет. Отступление гасит маркер `context-key` со ссылкой на `DEBT.md`. Норма —
  `docs/rules/11-domain.md`, «Context»; `docs/rules/app/11-domain.md`, «Context»;
  `docs/rules/app/10-architecture.md`, «Раскладка».

- **Норма app-яруса: кеш read-модели собирается фасадом и деревом библиотеки.**
  `docs/rules/app/16-caching.md` больше не велит писать `.Cached`, `.Invalidator` и
  `<ReadRepo>.Supervisor` руками: новый кеш MUST объявлять `use Core.Cache.ReadRepo` и
  `use Core.Cache.Invalidator`, а дерево `Core.Cache.ReadRepo.Supervisor` ставить в `children/0`
  контекста (`docs/rules/app/17-otp-concurrency.md`). Набор событий топика выводится из кодека
  семейства (`types/0` плюс ключи `__es_upcasts__/0`), локальный список строк и
  `<Aggregate>.Event.names()` MUST NOT; битый `aggr_id` по умолчанию сбрасывает кеш целиком;
  `invalidate/1` делает недоступными все ACL-скоупы id, а не «удаляет ключи»; read-модель на
  проекции объявляет `await:` топика. Рукописный кеш SHOULD мигрировать при следующем касании.
  Правка потребителя:
  1. `<ReadRepo>.Cached` → `use Core.Cache.ReadRepo, behaviour: <ReadRepo>` (`scope:` — если
     ACL-скоуп входил в ключ). Свои ключи, `Cachex.fetch`, разбор ошибок и эмиссию событий
     `requests_total` удалить.
  2. `<ReadRepo>.Invalidator` → `use Core.Cache.Invalidator, cache: <Cached>, topics: [...]`;
     локальный список тегов и `<Aggregate>.Event.names()` удалить; у read-модели на проекции
     добавить топику `await: <Проекция>`.
  3. `<ReadRepo>.Supervisor` удалить; в `children/0` контекста — один корень
     `{Core.Cache.ReadRepo.Supervisor, cache_opts()}`. `watch_list/0` и `stream_readers/0`
     собирать функциями дерева, `caches/0` — из `cache/0` фасада. Читатель инвалидатора — только
     `Core.Mq.Stream.Reader` (Kafka-инвалидатор невозможен), `instance:` курсора — из окружения.
  4. Ключи `store:` и `ttl_ms:` остаются как были; тумблеры переезжают в `config/runtime.exs`
     (`CACHE_ENABLED`, `CACHE_INVALIDATOR_ENABLED`), в prod оба включены.
  5. Контрактный тест behaviour гонять на `.Pg` и `.Cached` (`docs/rules/app/19-testing.md`,
     «Кеш»); доставку инвалидатору — `Core.Outbox.Test.drain/2` тем же обработчиком. Гонку чтения
     с инвалидацией и passthrough исключений store тестами потребителя не дублировать.
  Исходы обращений и счётчик `requests_total` не меняются; добавляются событие
  `[:cache, :invalidation]`, счётчик `invalidations_total` и алерт `CacheBrokenInvalidationId`
  (`docs/rules/app/21-observability.md`). Решение и цена — ADR-0109.

- **Тегированная форма union — ключ содержимого `content` вместо `fields`.** `dump` пишет
  `%{"type" => тег, "content" => содержимое}`, `load` читает только `content`; запись с
  `fields` — `:invalid_value`. Ключ был частью wire с 0.13.0 (`Core.Codec.Plugin, variants:`);
  сохранённые jsonb и события с `fields` переписываются до выкладки, upcast'ов у семейств нет.
  Ренейм wire жёсткий; `Core.Codec.Plugin.Variants.fields_key/0` оставлена
  `@deprecated`-константой для миграции, кодек её не использует, замена — `content_key/0`. Было:
  `%{"type" => тег, "fields" => …}` → стало: `%{"type" => тег, "content" => …}`.

- **`layout_lint` проверяет порядок блока описания и пустую строку после него.** Норма
  (`docs/rules/20-agreements.md`, «Порядок блока»): `@doc`/`@doc false` → `@deprecated` → `@since` →
  `@impl` → `@spec`; между `@spec` и первой клаузой — ровно одна пустая строка, блок без `@spec`
  прилипает к клаузе, внутри блока пустых строк нет. Скрипт
  `deps/core/scripts/layout_lint.exs` приезжает потребителю шагом `layout-check` и начнёт падать на
  его коде. Правка: поднять `@impl` выше `@spec`; добавить пустую строку между `@spec` и клаузами;
  убрать её у блока без `@spec` и внутри блока.

- **Pass-through-клаузы генерируемого кода возвращают связанный терм.** Реконструкция
  `{:error, reason} -> {:error, reason}` в `quote` заменена связкой `{:error, _} = error -> error`;
  реконструкция остаётся только при смене формы результата. На Elixir 1.21 форма результата
  сохраняется. На 1.20 связка в недостижимой клаузе схлопывает вывод типа в `dynamic()`, поэтому
  точность предупреждений у потребителя временно ниже: часть диагностик, которые ловились
  реконструкцией, может не появиться. Правка кода потребителя не требуется; `elixir:` не
  поднимается — 1.20 остаётся поддерживаемым.

- **Точная длина и точное значение Prim вместо вырожденных границ.** `min_len == max_len`
  у `Prim.String` и `min == max` у `Prim.Integer` / `Core.Prim.Decimal` — `CompileError`:
  вырожденный диапазон больше не задаёт точное значение. Было:
  `use Core.Prim.String, name: …, min_len: 3, max_len: 3` → стало:
  `use Core.Prim.String, name: …, len: 3`; было: `min: 5, max: 5` → стало: `exact: 5`.
  `len:` требует целое ≥ 1, `exact:` допускает 0. `__domain_type_opts__/0` по-прежнему отдаёт
  `min_len` / `max_len` и `min` / `max` — сахар раскрывается на компиляции. Правка потребителя:
  заменить пару одинаковых границ на `len:` / `exact:` во всех Prim.

- **Штатные дашборды PromEx выгружает core с миграцией legacy-панелей.** `mix core.dashboards.export`
  выгружает и штатные дашборды (`application`, `beam`, `phoenix`, `ecto`, `oban` — по наличию
  плагина в `plugins/0`), `Core.PromEx.Dashboards.defaults/1` включает их, `standard/0` — единственный
  API имён штатных дашбордов (`standard?/1` нет), а `stale/2` / `assert_fresh!/2` покрывают их
  наравне с подсистемными. Панели `graph` мигрируют в `timeseries`
  Grafana 11 с сохранением осей: единица, подпись, `min`/`max` и лог-шкала левой оси переходят в
  `fieldConfig`, вторая ось — в `fieldConfig.overrides` с `axisPlacement: right` из
  `seriesOverrides` (панели Garbage Collection и VM Load снова с двумя осями); в `System Limits`
  строка Thread Pool Size берётся с префиксом метрик приложения. Снимаются мёртвые аннотации и
  демо-значения переменных; панели-метки (`Application
  Name`, `Application Version`, `Application Modules Loaded`, `Application Git SHA`, `Application
  Git Author`, `Server URL`) получают `labelsToFields`, а панель `OTP Major Version` рендерится как
  в шаблоне PromEx — без `labelsToFields` и фильтра несуществующей метки `version`: PromEx отдаёт
  версию значением метрики, и фильтр оставлял панель без данных. Было: штатный дашборд —
  выгрузка `mix prom_ex.dashboard.export` (или вендоренная копия), проверкой свежести не покрыт →
  стало: выгрузка `mix core.dashboards.export`, `mix prom_ex.dashboard.export` для штатных
  дашбордов больше не используется. Правка потребителя: переэкспортировать каталог
  `mix core.dashboards.export --module MyAppApp.PromEx`; `uid` штатных дашбордов теперь от `otp_app`
  и имени файла, а не от `title` и имени модуля PromEx, — старые плитки в Grafana удалить; заголовок
  задаёт `app_title` в `dashboard_assigns/0`, точечной подмены `title` нет, а доменный дашборд под
  именем штатного — переименовать. Проверки свежести начнут падать до переэкспорта — это ожидаемо.

- **Память контейнера переехала из дашборда `workers` в новый дашборд `container`.** Панели
  «Container memory (anon)» и «Container memory over time» на метриках `Core.Cgroup.PromEx` ушли
  из `workers` в `container`; в набор `defaults/1` дашборд `container` входит по `Core.Cgroup.PromEx`,
  а не по `Core.Workers.PromEx`. Пороги переименованы: было
  `workers_container_memory_warning` / `workers_container_memory_critical` → стало
  `container_memory_warning` / `container_memory_critical` (умолчания те же,
  500 МБ / 1 ГБ). Правка потребителя: переименовать два ключа в `dashboard_assigns/0` и
  переэкспортировать каталог — `workers.json` больше не содержит панелей памяти контейнера,
  появился `container.json`. Без `Core.Cgroup.PromEx` в `plugins/0` панелей памяти контейнера нет.

- **Проверка формы панелей стала строже: `legendFormat`, `operation`, `by (...)`.** Проверка
  `Core.PromEx.Dashboards.form_violations/3` и `assert_form!/3` (норма —
  `docs/rules/app/21-observability.md`, «Форма панелей»): явный
  `legendFormat: null` — нарушение `:summary_legend`, а не исключение; `operation` фиксирована только
  в запросе, задающем `system`; `:variable_filter` проверяется только у `timeseries`; растущие метки
  берутся из `legendFormat` и `by (...)` запроса, а `le`, `quantile`, `job` и `instance` растущими не
  считаются; `without` и `on` не разбираются. Правка потребителя: перезапустить `assert_form!`;
  новые нарушения — по норме.

- Подписи (`use Core.Labels.Fields`) у `Core.View` читают декларацию представления: достаточно
  `labels:`, а `fields:` рядом с `use Core.View` — `CompileError` «спека поля и у декларативного
  типа». Раньше единственным способом подписать View был `fields:` со спекой каждого видимого
  поля. Было: `use Core.Labels.Fields, fields: […], labels: […]` → стало: `use Core.Labels.Fields,
  labels: […]`, скрытое поле — `:hidden`.
- Вид поля, который сведения не интерпретируют (`view:`, `form:`, `jsonb:` на любой глубине), у
  видимого поля декларативного хоста — `CompileError` при `use`; текст называет хост, поле и
  вид. Скрытое поле (`:hidden`) с таким видом законно. Было: такой вид мог дойти до сведений и
  уронить страницу событий `FunctionClauseError` на первом значении → стало: отказ сборки;
  правка — снять объявление подписей с View или скрыть поле.
- Ратчет полноты (`Core.Labels.CompletenessCase`) читает состав семейства из его реестра
  (`use Core.Union`) независимо от Codec-плагина: семейство с реестром проверяется и когда плагин
  лежит в другом приложении. Было: поле `union:` без плагина среди модулей `otp_app:` — провал
  «семейство неизвестно», даже если варианты объявлены в реестре → стало: провал «семейство
  неизвестно» только когда нет ни реестра, ни плагина. Правка кода потребителя не требуется;
  ложный провал уходит. У семейства без реестра, чей модуль объявляет ручной `types/0` со списком
  модулей, тип записи поля `union:` теперь `struct()` (было — объединение типов этих модулей):
  `types/0` — контракт wire-тегов.
- Варианты семейства — только из реестра: у смешанного Codec-плагина (`types:` рядом с `union:`)
  чужие декларативные типы больше не считаются вариантами и не получают владельца и поле варианта.
  Было: пробел необъявленного типа из `types:` указывал на поле `union:` → стало: пробел
  атрибутируется полю, где тип объявлен, а тип, не объявленный ни в одной нагрузке, ратчетом не
  проверяется. Текст провала прежний: владелец, поле и модуль без объявления.
- **Нагрузка события классифицируется ролью builder'а, а не конструктором `new/N`.**
  Было: структура по полям с ручным `new/N` в размер декларации считалась нагрузкой по полям —
  кодек событий выводил её wire из полей, а не плагином типа; однополевое представление
  (`new/1` у `Core.View`) проходило ту же эвристику. Стало: роль объявляет builder
  (`use Core.Es.Event.Payload` и `use Core.Es.ValueChanged`); структура по полям с ручным `new/N`
  кодируется плагином своего типа, представление — своим dump-only плагином (нагрузкой события
  его объявлять нельзя: загрузка события с ним — `ArgumentError`). Wire событий, у которых
  нагрузку выводят builder'ы, не меняется. Проверка `subject: :aggregate_id` идёт по декларации
  нагрузки, а не по роли: не-UUID `aggregate_id` у нагрузки-сущности с плагином — `CompileError`
  (было — молча пропускалось). Правка потребителя: если структура по полям с ручным `new/N` была
  нагрузкой и ожидалась wire-форма по полям — объявить нагрузку через
  `use Core.Es.Event.Payload`; представление (`Core.View`) нагрузкой события не объявлять.
- **Ратчет полноты: Prim с custom-видом и Prim-вариант видимого `union:` без вида — пробел.**
  `Core.Labels.CompletenessCase` считает известным только вид `Kind.of/1` вне `{:unkinded, _}` и
  `{:custom, _}`: было — Prim со своим kind и Prim-вариант видимого `union:` без `Core.Labels.ID` /
  `Core.Labels.Text` проходили ратчет и падали только на странице событий; стало —
  `{:error, %{unkinded: [{владелец, поле, модуль}]}}` с тем же ключом, что у id без вида
  (было `:ok`). Правка потребителя: объявить вид у Prim-варианта (`use Core.Labels.ID` или
  `use Core.Labels.Text`) или скрыть поле-семейство; у обычного `prim:`-поля с custom-видом вида
  в сведениях нет — объявить его или скрыть поле.
- **`now/0` / `today/0` у Prim даты и времени: конфигурационная ошибка больше не доменная.**
  Ветка `{:error, %Error{code: :invalid_datetime | :invalid_date}}` при неприводимом `tz:` была
  достижима только на неверном `config :core, tz:`, который `Core.Config.validate!/0` отсекает на
  старте: было — доменная ошибка с `detail: tz`; стало — `ArgumentError` от `shift_zone!`.
  Формы результата на валидной конфигурации не меняются: `{:ok, _}` и доменные отказы `new/1`
  (bounds) как были. Правка потребителя не требуется; сопоставление с `:invalid_datetime` на
  результате `now/0`/`today/0` теряет мёртвую ветку.
- **`Repo.Sc` в чужом процессе деградирует вместо падения.** `put/2` / `find/3` на контексте, чья
  таблица создана другим процессом, раньше падали `ArgumentError` (приватная ETS доступна только
  владельцу, а проверка живости таблицы её не отсекала): было — исключение в репозитории, которому
  передали контекст из другого процесса; стало — no-op и `nil`, как при выключенном кэше, запись
  идёт широким diff дочерних строк. Так же `delete/1` / `clear/1` чужую живую таблицу не удаляют
  и не чистят (было — `ArgumentError`). Повторный `init/1` в процессе-владельце переиспользует
  свою таблицу вместе с эталонами и кэш не сбрасывает; сброс — `clear/1`. Правка потребителя не
  требуется; код, ловивший это исключение, упрощается.
- **Потеря аренды читателей Kafka и DLQ — один код `:lease_lost`.** Оба читателя сообщают о
  потерянной аренде одинаково: `%Error{code: :lease_lost, ns: :mq}` с одним текстом и detail
  `%{scope: :kafka | :dlq, …}` (`topic`/`partition` у Kafka, `id` у DLQ). Было —
  `:kafka_lease_lost` и `:dlq_lease_lost` с разными текстами; стало — один код и одна форма
  detail. Правка потребителя: сопоставление с прежними кодами перестаёт срабатывать — было
  `%Error{code: :kafka_lease_lost}` / `:dlq_lease_lost`, стало `%Error{code: :lease_lost}`.
- **Общие gauge'и `Core.Mq.PromEx` читаются только из `snapshot/1` читателя.** Было — адаптер без
  `snapshot/1`, но с `metrics/1` или `info/1`, попадал в общие gauge'и; стало — плагин читает только
  снимок, и reader без `snapshot/1` в метриках не наблюдается. Kafka-ветка аренды и лагов осталась
  отдельной и читает `info/1` своей формы; имена метрик, метки и агрегация по нодам не изменились.
  Правка потребителя: реализовать `snapshot/1` (`Core.Mq.ReaderReliable.snapshot`), было —
  `metrics/1` / `info/1` как источник gauge'ей, стало — `snapshot/1`.
- **`@pg` — структура `Core.Repo.Pg.Config`.** `use Core.Repo.Pg` и `use Core.Repo.Pg.StateStored`
  кладут конфигурацию структурой с обязательными полями вместо map; реализации и кастомные методы
  читают те же ключи по именам, поэтому `Repo.Pg.get_by(@pg, …)` работает без правок. Правка
  потребителя нужна, только если конфигурация собиралась руками или перебиралась как map: было
  `%{…}`, стало `%Core.Repo.Pg.Config{…}`; при правке ключа — было `Map.put(@pg, …)`, стало
  `%{@pg | …}`.
- **`Core.Es.Store.Write.append/4` принимает `Core.Es.Store.Write.Plan`.** Данные записи пачки
  событий стали структурой: `event_codec`, `outbox`, `mismatch` обязательны, `continuous?`,
  `key_reservations`, `taken`, `dao`, `codec` — свойства builder'а. Правка потребителя: map →
  `%Core.Es.Store.Write.Plan{…}`; оба write-builder'а уже собирают план.
- **`decide/2` с причиной не `%Error{}` — `ArgumentError` с агрегатом и командой.** Решение
  агрегата, вернувшее причину не `%Core.Error{}`, отвергается в единственной точке применения
  решения (`Agg.execute/2`): было — `CaseClauseError` в глубине свёртки, без имени агрегата и
  команды; стало — `ArgumentError`, называющий агрегат и модуль команды, одинаково для одиночной
  команды и цепочки. `%Error{}` проходит как раньше, `code`, `ns` и `detail` не меняются. Правка
  потребителя не требуется; ловивший `CaseClauseError` вокруг `execute/2` упрощается.
- **`repo:` больше не расщепляет транзакцию команды.** `dao` и `codec` команды — из конфигурации
  реализации write-репозитория (`__es_read_cfg__/0`): чтение состояния, `append`, резервы ключей,
  guard «вне транзакции» и повтор идут на одном `dao`. Было — транзакцию открывал
  `Core.Config.dao/0`, а чтение и `append` шли на `repo:`, поэтому откат колбэка не откатывал
  события; стало — одна транзакция, и `Agg.Process.execute` при `repo:` вне `Core.Config.dao/0`
  больше не даёт двух транзакций. Ручная реализация behaviour обязана отдать функцию
  конфигурации: без `__es_read_cfg__/0` (не собрана `use Core.Es.Aggregate.Repo.Pg`) —
  `CompileError` при объявлении процесса; обёртке над сгенерированной реализацией достаточно
  `defdelegate __es_read_cfg__(), to: …`. Правка потребителя не требуется; тест, рассчитывавший
  на прежнее расщепление, меняет ожидание.
- **`Core.Es.Transact.run_counted/2` — внутренний вход библиотеки.** Схема опций и умолчание
  `retries:` объявлены один раз у `run/2`; `run_counted/2` помечен `@doc false` и остаётся только
  для telemetry процесса агрегата. Было — второе публичное имя того же цикла повтора; стало —
  один публичный вход. Правка потребителя: кто звал `run_counted(fun, opts)`, зовёт
  `run(fun, opts)`; число повторов наружу больше не отдаётся.
- **Дедлайн команды — `%Error{}` в обоих режимах, `timeout:` действует и при `enabled: false`.**
  Было: при `enabled: true` истёкший дедлайн и исключение в решении давали exit вызывающему, при
  `enabled: false` дедлайн не действовал вовсе, а просрочка в очереди процесса на id молча
  дропалась. Стало: `execute` возвращает только `{:ok, Version.t() | nil} | {:error, %Error{}}`,
  истёкший дедлайн — `%Error{kind: :app, ns: :es, code: :deadline_exceeded}` с detail
  `%{aggregate_id: <дамп>, phase: :queue | :read | :commit}`; после дедлайна нет ни чтения, ни
  записи, ни commit, а `GenServer.call` ждёт дедлайн плюс запас 1 000 мс. Ошибка колбэка
  `{:error, reason}` возвращается как есть; исключение в `decide`, `evolve` или колбэке — не исход
  команды (при `enabled: false` raise, при `enabled: true` exit). После остановки дерева
  `enabled: true` даёт `RuntimeError` «дерево остановлено», `enabled: false` работает. Telemetry
  `result` — `:ok`, `:version_mismatch`, `:error`; `:timeout` — `GenServer.call` не дождался
  процесса за дедлайн плюс запас, `:exit` остаётся только за смертью процесса и exit вызывающему.
  На HTTP-границе ошибка дедлайна — 503 с константным кодом и текстом (`Core.Web.ErrorMapper`),
  уровень лога `:warning`; `message` прикладной ошибки наружу не уходит, отчёт о критической
  ошибке не зовётся, а `Retry-After` приложение ставит по своему решению.
  Правка потребителя: было `catch_exit(Process.execute(...))`, стало `{:error, %Error{}}` в той же
  ветке, что и остальные отказы; `timeout:` теперь действует и при `enabled: false`; кто полагался
  на exit при остановленном дереве — ловит `RuntimeError` или не останавливает дерево под вызовом.
- **`%Core.Codec.Field{}` и модуль `Core.Codec.Field` удалены.** Грамматику спеки поля разбирает
  `Core.Field` (`Core.Field.Spec` — виды и allowlist хоста, `Core.Field.declare!/3` — декларация в
  IR), второго разбора и второй формы поля нет. Ролевые атрибуты и их читатели удалены:
  `__struct_fields__/0`, `__es_payload_fields__/0`, `__es_value_changed__/0`,
  `Core.Struct.declared_fields/1`, `Core.Es.Event.Payload.declared_fields/1`,
  `Core.Es.ValueChanged.declared/1`. Единственная интроспекция полей — `__core_fields__/0` (читает
  `Core.Field.introspect/1`), вариантов — `__core_variants__/0`. Правка потребителя: было
  `Core.Codec.Field.struct_fields(M)` / `M.__struct_fields__()`,
  `M.__es_payload_fields__()`, `M.__es_value_changed__()`; стало `Core.Field.introspect(M)`.
  `Core.Codec.Field.fields!/2`, `variant_fields!/4`, `normalize!/3`, `subjects/1`,
  `destroyable_places/1` и `typespec/1` удалены: поля объявляет декларация типа, а не плагин.
- **`Core.Struct` порождает `t()` и `write_t()`.** `t()` — чтение: на каждом ПДн-месте
  (`personal: true` у поля, элемента `list:` или значения `map:`, а также у каждого места с Prim
  `personal: true`) `Core.Es.Personal.Destroyed.t()`. `write_t()` — запись, без уничтоженного
  значения: `entity:` ссылается на `write_t()` вложенной структуры, `union:` — на типы записи
  вариантов, `list:`/`map:` проецируются поэлементно и по значению; без ПДн-мест
  `@type write_t :: t()`. Было — единственный `t()`. Правка потребителя: читать `t()`, принимать и
  отдавать на запись `write_t()`; команда по полям уже типизирована записью.
- **`destroyable:` удалён.** Отдельной разметки уничтожимого значения нет: ПДн-место объявляет
  Prim или поле с `personal: true`, а уничтоженное значение появляется в типе чтения само. Было
  `holder: [prim: Holder, destroyable: true]`; стало `holder: [prim: Holder, personal: true]` (или
  `personal: true` у Prim `Holder`). В структуре, нагрузке и View `destroyable:` — `CompileError` с
  текстом об удалении. `Core.Es.Cmd` вместо `destroyable:` отказывает `personal: true` с путём до
  поля; персональные Prim без `personal: true` у команды по-прежнему допустимы.
- **`subject:` выбирает только субъекта, ПДн-место объявляет `personal: true`.** У поля нагрузки
  субъект по умолчанию — `:aggregate_id`; субъект — `:aggregate_id`, поле нагрузки
  (`{:payload, поле}` или имя) или соседнее поле структуры (`{:local, поле}` или имя). `subject:`
  без ПДн-места в поддереве, переопределение `subject:` под `personal: true`, субъект не UUID-Prim
  или сам ПДн — `CompileError`; персональный Prim без `subject:` допустим. Было — `subject:` на
  поле включал шифрование поля верхнего уровня и требовал `subject:` у персонального Prim; стало —
  шифруется каждое ПДн-место, `subject:` только называет субъекта. Правка потребителя: поле,
  которое шифровалось только через `subject:` при не персональном значении, получает
  `personal: true` (шифруется так же) или теряет `subject:` (значение остаётся открытым); у поля
  персонального Prim `subject:` можно убрать, если субъект — агрегат.
- **Непрозрачный тип в нагрузке требует `personal: true` / `personal: false`.** `entity:` без
  `__core_fields__/0`, `union:` и `type: :map` без флага — `CompileError` вместо открытого значения
  в истории. У `union:` с ПДн в декларативных вариантах хватает только `personal: true`:
  `personal: false` — тоже `CompileError`, иначе место варианта осталось бы открытым. Правка
  потребителя: было `[entity: Opaque]` / `[union: Family]` / `[type: :map]`; стало
  `[entity: Opaque, personal: false]` (или `personal: true`, если значение шифруется) и так же для
  остальных.
- **`default:` — одно типизированное значение.** У структуры оно же значение `defstruct`; Codec
  подставляет его при отсутствующем wire-ключе без промежуточного dump/load. Явный `null`
  `default:` не заменяет: у `optional: true` это `nil`, у обязательного поля — ошибка загрузки. У
  нагрузки события `default:` — `CompileError`: её развитие идёт новым тегом и апкастом. Было —
  `default:` wire-литерал, который загрузка грузила как записанный (в плагине) и типизированное
  значение (в структуре); стало — один смысл. Правка потребителя: `default: "new"` у `enum:` →
  `default: :new`, `default: "1"` у Prim числа → типизированное значение, у нагрузки уберите
  `default:` и заведите новый тег с апкастом.
- **Маркеры и `{"$pd": …}` стоят на каждом ПДн-месте.** Элементы `list:`, значения `map:` и поля
  вложенных сущностей шифруются по месту; `set:` и ключ `map:` с ПДн-листом — контейнером целиком.
  AAD вложенного места — `event_id` и путь от корня `payload` (wire-ключи, индексы, ключи словаря);
  у верхнеуровневого поля адрес прежний, поэтому записанная история читается как раньше.
  Нагрузка-Prim с ПДн даёт `{"$pd": …}` вместо самого значения, нагрузка-сущность — места её
  декларации. Код потребителя не меняется, если ПДн был размечен на верхнем уровне; новый формат
  появляется только у вложенных мест.
- **`Payload.new/N`, `draft/1` и `dump` — защита записи по ПДн-плану.** `%Destroyed{}` на любом
  ПДн-месте, в том числе вложенном, и непустое ПДн-значение при `nil` субъекте отвергаются
  (`ArgumentError`; на верхнеуровневом поле с `subject:` по-прежнему `FunctionClauseError`).
  Команда, собиравшая событие из уничтоженного значения через `draft/1`, получает отказ — новый
  event с уничтоженным ПДн запрещён.
- **Нагрузка-сущность и места `union:` / `type: :map` отвергают `%Destroyed{}` так же.** `dump`
  нагрузки-сущности (`:plugin`) проверяет план записи до дампа: уничтоженное значение на
  вложенном месте даёт `ArgumentError`, а не маркер с телом `{}`. Декларативный вариант `union:` с
  ПДн обходится только `personal: true` (шифруется всё значение варианта): без флага или с
  `personal: false` — `CompileError` с путём до поля. Правка потребителя: было `[union: Family,
  personal: false]` над ПДн-вариантами; стало `personal: true`.
- **Типы `draft/1`, `new/N` и `Payload.new/N` — проекция записи.** `@spec draft` и `@spec new`
  события ссылаются на `write_t()` нагрузки (у нагрузки без `write_t()` — на `t()`), `new/N`
  нагрузки и `ValueChanged` возвращают `write_t()`. Тип чтения (`t()`) по-прежнему допускает
  `%Destroyed{}` — его собирает загрузка. Правка потребителя не требуется; код, полагавшийся на
  `t()` в типе результата конструктора, сужается.
- **`Inspect` нагрузки и структуры скрывает ПДн-место, а не поле.** Значение места —
  плейсхолдер `%Core.Es.Personal.Hidden{}`; открытые поля и открытая часть списка остаются в
  выводе. Было — поле исключалось целиком (`@derive Inspector, except:`).
- **Кодек события отдаёт `__es_personal__/0`; `__es_subjects__/0` удалён.** План —
  `%{Событие => [%{path: [wire-ключ | :each], subject: :aggregate_id | {:path, путь}}]}`.
  Потребителю, читавшему `__es_subjects__/0`, — `__es_personal__/0`; путь — атомы wire-ключей и
  `:each` для элемента `list:`/значения `map:`, субъект — `:aggregate_id` или `{:path, путь}`.
- **`{"$pd": null}` читается как `%Core.Es.Personal.Destroyed{}` на каждом ПДн-месте.** Включая
  вложенные поля сущностей, элементы `list:`, значения `map:` и контейнеры `set:`/`map:` с ПДн в
  ключе; у `union:` с `personal: true` уничтоженное значение возвращается до выбора варианта, Codec
  варианта не вызывается. Раньше вложенное уничтоженное значение давало ошибку загрузки, и событие
  с ним было нечитаемым. Открытая часть нагрузки (соседние поля, открытые элементы списков)
  читается; код потребителя не меняется, а `new/N`/`dump` уничтоженное по-прежнему отвергают.
- **Нагрузка-Prim с `personal: true`.** После уничтожения ключа событие читается с
  `payload: %Destroyed{}`, тип чтения события дополнен `Core.Es.Personal.Destroyed.t()`. `new/N`
  остаётся типом записи; клаузы `evolve/2`, разбирающие такую нагрузку, должны учитывать
  уничтоженное значение. Маркер ПДн-значения не на своём месте (`{"$pd": …}` вне ПДн-места, в том
  числе внутри вложенной сущности) — ошибка загрузки `:invalid_value` с `detail: %{field: …}` поля
  объявления; нерасшифрованный шифротекст — `:sealed_personal_value`.
- **Проекция считает событие персональным по ПДн-плану, а не по верхнеуровневым полям.**
  Проекция над событием только с вложенными ПДн-местами требует
  `Core.Es.Personal.Event.KeyDestroyed` в `events:` или `personal: false`, иначе — `CompileError`.
  Снапшот не пишется и отвергается, если уничтоженное значение пришло на любом месте нагрузки;
  снапшот агрегата с ПДн — только когда все места, включая вложенные, под `:aggregate_id`.
- **Read-путь понимает уничтоженное значение на вложенном месте.** Подписи и OpenAPI-схема
  события: деталь сведения — `kind: :destroyed` без `value`, wire страницы — `{"$destroyed": true}`
  по пути (свойство вложенной сущности, элемент `list:`, значение словаря). Раньше признак был
  только у поля верхнего уровня с `subject:`; теперь живое ПДн-значение места выходит открытым
  wire, а уничтоженное — признаком. Схема `payload` описывает форму на любой глубине (тип её
  по-прежнему не задан — нагрузка описывается кодеком).
- **`Core.Es.EventCompatCase`, `Core.Es.ProjectionCase` и `Core.Es.Personal.Test` работают по
  ПДн-плану.** Открытая фикстура не должна содержать personal-значений вне мест на любой глубине,
  уничтоженный вариант — `{"$pd": null}` на каждом месте, `destroyed/2` ставит `%Destroyed{}` на
  каждом месте. Фикстура тега с непустым планом требует уничтоженного варианта. Проекция, не
  обработавшая `%Destroyed{}` на вложенном месте, теперь валит `ProjectionCase` — обработайте место
  явно (очистить, замаскировать, `NULL`); оставшееся в результате `project/1` уничтоженное значение
  даёт `{:destroyed_left, путь}`.
- **`Core.Es.ValueChanged` применяет ПДн-план к обеим сторонам.** `old_value`/`new_value` —
  отдельные места; тип чтения допускает `%Destroyed{}`, `new/2` — нет. Wire-форма не изменилась.
- **State-stored строка хранит `%Destroyed{}` как `{"$pd": null}`** и читает его без обращения к
  хранилищу ключей; живое ПДн в mutable-строке остаётся открытым. Маппинг на любой глубине —
  `Core.Es.Personal.State.dump/1` / `load/1`; ключ `$pd` в такой строке зарезервирован.
- **Пакет UUIDv7 сменился: `uuidv7` 1.0 → `uuid_v7` 0.6.** Старый `uuidv7` 1.0 внутри
  миллисекунды выдаёт случайный порядок битов; `uuid_v7` ведёт строго возрастающий ns-счётчик,
  поэтому v7-Prim монотонны. `UUIDv7` больше не реализует `Ecto.Type` — Ecto-тип нового пакета
  `UUIDv7.Type`: было `@primary_key {:id, UUIDv7, autogenerate: true}` → стало
  `@primary_key {:id, UUIDv7.Type, autogenerate: true}` (и то же для `@foreign_key_type`).
  `UUIDv7.Type` компилируется только при доступном `Ecto.Type`; core приносит Ecto через
  `ecto_sql`, поэтому у потребителя модуль есть — отдельная зависимость не нужна.
  `UUIDv7.timestamp/1` → `UUIDv7.extract_timestamp/1`; timestamp-формы `UUIDv7.generate/1` и
  `UUIDv7.bingenerate/1` удалены — остались нуль-арные `generate/0` и `bingenerate/0`, UUID
  от заданной метки реализуется на месте вызова. Правка нужна только тем, кто обращался
  к `UUIDv7` напрямую: `Core.Prim.UUID` и все v7-Prim переходят без правок кода.

- **`Core.Options.def/1,2` удалены: подменный `def` один — у `Core.DefAnnotation`.**
  `use Core.Options` и `@opts_schema` работают как прежде; код потребителя, вызывавший
  `Core.Options.def/1,2` напрямую, заменяет его `Kernel.def`.

- **`@opts_schema` над динамической головой без тела и над `Kernel.def` / `def` без тела —
  `CompileError`.** Раньше атрибут оставался висеть и мог достаться следующему `def`; теперь
  движок отклоняет его при раскрытии: «динамическая голова без тела не поддерживается» или
  «раскрыт мимо движка». Аннотация ставится только над `def` с телом или над статической
  головой без тела. Правка потребителя: снять `@opts_schema` с такой головы.

- **Тексты `CompileError` для `@opts_schema` над `defp` / `defmacro` / `defdelegate` и висячего
  атрибута — общие тексты `Core.DefAnnotation`.** Диагностика размещения больше не называет схему
  опций: было «схема опций — только у def» / «раскрыт мимо Core.Options» → стало
  «аннотация — только у def» / «раскрыт мимо движка». Потребитель, сверяющий текст отказа,
  обновляет ожидание.

- **Read-модель, чьё View отдаётся после `Projection.await/3` или `await/4`, не кешируется.**
  Норма `docs/rules/app/16-caching.md`: read-модель, чьё View отдаётся после
  `Projection.await/3` или `await/4` (`:projected` или `Query` с `wait:`), MUST NOT
  кешироваться. Событийная инвалидация идёт через очередь и брокер и не обязана опережать
  `await`, поэтому и ответ команды, и последующий GET клиента шли бы через снимок до
  инвалидации, хотя 200 обещает, что GET видит запись. Правка потребителя: снять `.Cached` с
  такого ReadRepo либо не отдавать его View после `await`; синхронная инвалидация после commit
  нормой не становится.

- **Доставка outbox различает transport- и record-отказ.**
  `Core.Outbox.Delivery.publish/2` и `publish_many/2` возвращают
  `%Core.Outbox.Delivery.Failure{class: :transport | :record, error: %Core.Error{}}`. Было:
  `{:error, index, %Error{}}` → стало: `{:error, index, %Failure{class: ..., error: %Error{}}}`
  (у `publish/2` — `{:error, %Failure{}}`). `Poller` принимает и старую форму `%Error{}` как
  `:record`: прежняя семантика сохраняется, transport-защиты у такой реализации нет.
  `Delivery.Mq` относит к `:record` и отказ брокера Kafka `{:error_code, 2 | 10}`
  (`CORRUPT_MESSAGE`, `MESSAGE_TOO_LARGE`): повтор такой записи бесполезен, теперь она
  доходит до `:failed` по `max_attempts`, а не повторяется бесконечно; прочие отказы
  брокера и соединения — `:transport` и `attempts` не расходуют. Было: любой отказ writer'а
  — одна общая политика повторов; стало: `:failed` только для poison-записи, ретраи — для
  transport. Потребителю с собственным `Delivery` вернуть `%Failure{}` из
  `publish`/`publish_many`; `Delivery.Mq` классифицирует из коробки. Решение — ADR-0107.

- **`Record.reserve/4` больше не инкрементит `attempts`, `record_failure/4` инкрементит.**
  Было: одна резервация — одна попытка, любой отказ расходовал `max_attempts`. Стало:
  `attempts` считает record-отказы (кодирование, невалидная нагрузка/ключ/заголовки);
  transport-отказ, `requeue`/`release` и падение цикла до `save_results` счётчик не меняют.
  Окно до `:failed` — `max_attempts` × backoff record-отказов, рестарт брокера в него больше
  не входит. Старые строки с `attempts`, накопленными transport-отказами, не мигрируются:
  первое окно после обновления может быть короче.

- **Смысл `outbox_delivery_total{outcome="failed"}` и `outbox_poller_failed_total` сужен до
  record-терминала; `errors` строки содержит только record-отказы.** Имена событий, метрик и
  алертов не менялись; transport-причина — лог `class=transport` и telemetry.
  `OutboxFailedDelivery` — record-терминал, затянувшийся transport-отказ ловит
  `OutboxOldestNewHigh`.

- **Норма оформления: составной возврат.** `docs/rules/20-agreements.md`, «Стиль кодирования»:
  область — литерал возврата и вложенные в него литералы. Слот с именем — значение пары карты,
  поле структуры, значение пары keyword-списка с литеральным ключом — MAY оставаться вызовом:
  имя стоит рядом со значением. Результат вызова — элемент кортежа или списка без имени вместе
  с другими значениями — MUST быть привязан к переменной до сборки литерала; то же — для ключа
  пары карты; внутри значения слота с именем — на тех же основаниях. Вызов MAY остаться всем
  возвращаемым значением без привязки. Привязка MAY быть `=`-клозой `with`; короткая
  `do:`-форма — когда тело помещается в строку. Reference `Order.Client.Usecases` переписан:
  поведение, тип результата и порядок вызовов не меняются. Правка потребителя: было
  `{:ok, {Mod.fun(...), id, version}}` → стало
  `with {:ok, version} <- ..., x = Mod.fun(...), do: {:ok, {x, id, version}}`; правки в
  возвращаемых картах и структурах не требуется, если вызов — непосредственное значение слота
  с именем: такие привязки MAY быть свёрнуты обратно.

- **Норма app-яруса: форма каталога ошибок.** `docs/rules/app/12-errors.md`, «Каталоги агрегатов»:
  каталог с доменными кодами MUST объявлять `domain/3` и `domain/4`; `domain/4` — default head
  `def domain(module, code, detail, message \\ nil)`, а не делегирующая клоза `domain/3`. Каждая
  клоза принимает `message` и использует `message || "текст"`; один `@doc` и `@spec` на арность,
  `@ns` — атрибут, прикладные ошибки — `app/3` с модулем-источником и `app/2` без;
  `@type code` и catch-all MUST NOT. Каталоги reference переведены на эту форму; сборка
  продолжает звать `domain/3`, а пропущенный код остаётся `FunctionClauseError`. Правка
  потребителя: клозы `domain/3` дополнить аргументом `message` и текстом по умолчанию, добавить
  default head `domain/4` и оставить один `@doc` / `@spec` на арность; коды, `ns` и поведение не
  меняются.

- **Норма оформления: карты-константы.** `docs/rules/20-agreements.md`, «Стиль кодирования»:
  литеральная карта — непосредственное значение атрибута модуля — с более чем одной парой MUST
  стоять по паре на строке; одна пара MAY оставаться в строке атрибута. Вне нормы `@type` /
  `@typep` / `@opaque` / `@spec` / `@callback`, структуры `%Mod{...}`, pattern-карты и карты внутри
  списков, keyword-списков и `for`; вложенные карты значения не обходятся. Проверка
  `CredoChecks.ConstantMapPerLine` включена в `mix credo --strict` и consumer-конфиг; карты
  библиотеки, reference и фикстуры-потребителя разбиты сразу, ратчета нет. Правка потребителя:
  было `@tag_by_mod %{A => "a", B => "b"}` → стало по паре на строке; `mix format` карту сам не
  разбивает.

- **Норма app-яруса: размещение Prim.** `docs/rules/app/11-domain.md`, «Prim и Enum»: Prim или
  Enum MUST объявляться `defmodule` в файле владельца по умолчанию; отдельный файл
  `<owner>/<prim>.ex` MAY заводиться, только когда значение нужно за пределами владельца (другой
  агрегат, read-модель, web, оглавление контекста, схема репозитория (persist)) или вложение даёт
  цикл компиляции; значение без владельца MUST лежать в `values/` контекста модулем
  `<BC>.Values.<Value>`; общий модуль примитивов (`Project.Prim`, `<BC>.Prim`) MUST NOT. Reference
  переведён: `Order.Status` вложен в `order.ex` до `use Core.Struct`, `Orders.ActorID` стал
  `Orders.Values.ActorID` под `values/`. Имя `Order.Status` и тип `Status.t()` не меняются; у
  `ActorID` меняется имя модуля. Правка потребителя: Prim или Enum с единственным потребителем
  перенести `defmodule` в файл владельца, значение без владельца — в `values/` контекста, общий
  модуль примитивов расформировать по владельцам; алиасы `Project.Domain.Orders.ActorID` →
  `Project.Domain.Orders.Values.ActorID` обновить в событии, командах, usecase и тестах.

- **`CredoChecks.UseOptsPerLine`: единственная опция `use` — на своей строке.** Исключение
  «единственная опция MAY оставаться в строке `use`» убрано: норма `docs/rules/20-agreements.md`,
  «Стиль кодирования», снова безусловна, чек повторяет её, таблица `docs/rules/app/20-agreements.md`,
  «Настройки Credo», обновлена. Исключение появилось только ради согласования нормы с проверкой и
  противоречило смыслу правила — опции `use` читаются построчно как таблица, — поэтому снято с
  обеих сторон. У потребителя `mix credo --strict` начнёт указывать на одиночные опции, включая
  шапки тестов. Правка потребителя: было `use ExUnit.Case, async: true` → стало
  `use ExUnit.Case,` и `  async: true`; `.credo.exs` не меняется.

- **`boundary_lint` проверяет роли внутри контекста: `aggregate-io` и
  `orchestration-location`.** Норма — `docs/rules/app/10-architecture.md`, «Роли
  внутри контекста»: контекст остаётся одной Boundary, но доменное решение
  не делает I/O, usecase оркестрирует, исходящий адаптер не выбирает,
  не фильтрует и не сортирует по смыслу операции и не зовёт usecases.
  Термины — `CONTEXT.md`, «Доменное решение», «Исходящий адаптер»;
  решение — ADR-0115. Почему: сборка видит границу контекста, но не
  роль модуля внутри неё, и адаптер с сортировкой оставался вне
  проверки. Агрегат (`use Core.Es.Aggregate` или
  `entity:` репозитория) не делает I/O: `Repo` / `ReadRepo` / `Query`,
  `Ecto.*`, `Req.*`, `Oban.*`, `File.*`, `Core.Config.repo!/1` и
  `repo/1`, `Core.External`, `Core.Mq`, `Core.PubSub`, `Core.Es.Store`,
  `Core.DAO.Lock`, `<Root>.Infra.*`. Транзакция и процесс агрегата — в
  usecase: `Core.Es.Transact.run/run_counted` и
  `<Aggregate>.Process.execute` вне `*.Usecases`,
  `Core.DAO.Transact.run/2,3` вне `*.Usecases`, `*.Repo.Pg` и
  `<Root>.Domain.*.Process`. Шаг `boundary-check` (и
  `boundary_lint --consumer`) начнёт падать на коде потребителя,
  только в `lib/`. Было: агрегат зовёт `Repo` / `Ecto` / `Req`, а
  транзакция живёт в контроллере или адаптере → стало: агрегат
  возвращает решение, usecase зовёт решение и репозиторий в
  транзакции. Осознанное отступление — маркер правила над `defmodule`
  и раздел в `DEBT.md`.

- **Штатные дашборды PromEx рендерятся из шаблонов `:prom_ex` как есть.** `application`, `beam`,
  `phoenix`, `ecto`, `oban` больше не рендерятся из шаблонов core (ADR-0121, заменяет ADR-0116):
  копий upstream-шаблонов в библиотеке нет, миграции legacy-панелей и исправлений по заголовкам
  в пути штатных дашбордов нет, `refresh` задаёт upstream, а не `dashboard_refresh` (он действует
  только на дашборды подсистем). Выгрузки возвращаются к форме upstream: legacy-панели `graph`,
  upstream-единицы (`decbytes` у phoenix, `bytes` у beam), мёртвые аннотации и демо-значения
  переменных oban; правки копий core (`Bps`/`ops`, `spanNulls`, колонка `Status`) уходят. После
  обновления core переэкспорт `mix core.dashboards.export --module <PromEx>` обязателен; имена
  файлов и `uid` не меняются, поэтому старую плитку в Grafana удалять не нужно. Для потребителей
  на пререлизе с ADR-0116 выгрузки возвращаются к форме upstream.
  `assert_form!/3` выгрузки штатных дашбордов больше не проверяет — ни правила формы, ни сверку
  серий; сверка PromQL с метриками, объявленными плагином дашборда и `PromEx.Plugins.PromEx` с
  опциями из `plugins/0` (селектор `metric{...}`, `__name__=~"…"` и `label_values(...)`;
  непонятная форма и необъявленная метрика — нарушение, выгрузка плагина вне `plugins/0`
  пропускается), остаётся для выгрузок дашбордов подсистем. Сторожа upstream-шаблонов больше
  нет: обновление `prom_ex` меняет выгрузки молча, дрейф ловит `assert_fresh!/2` потребителя.
  Правка потребителя: было — выгрузки из шаблонов `priv/dashboards/standard/*.json.eex` core
  под проверкой `assert_form!/3`; стало — только переэкспорт. `migrate_graph_panels/1` остаётся
  публичной для legacy-дашбордов приложения; норма —
  `docs/rules/21-observability.md`, «Дашборды PromEx», и `docs/rules/app/21-observability.md`,
  «Выгрузки дашбордов».

- **`Core.DAO.Savepoint.run/2` вне транзакции — `ArgumentError`.** Вызов без открытой транзакции
  раньше доходил до Postgres и падал `Postgrex.Error` (`no_active_sql_transaction`), из которого
  не видно места вызова; теперь проверка `repo.in_transaction?/0` бросает `ArgumentError` с
  меткой `DAO.Savepoint` до первого SQL. Правка потребителя: было `rescue Postgrex.Error` вокруг
  `Savepoint.run/2` — стало `rescue ArgumentError` либо открыть транзакцию выше; успешный путь
  не меняется. Аннотация `@savepoint` — ниже, в «Новое».

### Новое

- **`CredoChecks.StartLinkOpts` и `ignore:` у проверок опций.** Новая проверка видит
  `def start_link(opts)` с переменной `opts` в голове и без `@opts_schema`: опечатка в опциях
  старта процесса ловится у библиотеки и у потребителя. Не срабатывает на `defdelegate`, пасс-тру
  `Supervisor.start_link(children, opts)`, определения внутри `quote` и `start_link` с литералом;
  атрибут схемы ищет сквозь `@doc`, `@spec` и `@impl`. У `StartLinkOpts`, `OptsSchema` и
  `UseOpts` появился параметр `ignore:` — список `"path:fun/arity"` принятых нарушений; запись
  без нарушения — отдельное замечание. Правка потребителя — в «Ломающих изменениях контракта».

- **Параметры `CredoChecks.UseOpts`.** Зашитые исключения проверки стали параметрами `wrapper:`
  (путь файла обёртки Prim) и `prologue:` (функции разбора опций и их модули); значения по
  умолчанию повторяют прежнее поведение библиотеки. Потребитель MAY назвать свой файл обёртки и
  свой пролог, не правя `deps/core`. Правка потребителя не требуется.

- **`CredoChecks.OptsDisable`: подавление проверок опций запрещено.** `# credo:disable-for-*`
  (`-for-next-line`, `-for-lines:N`, `-for-this-file`, `-for-previous-line`) для
  `CredoChecks.OptsSchema`, `CredoChecks.UseOpts` и `CredoChecks.StartLinkOpts` — замечание:
  комментарий обходит ратчет и не виден в конфиге, законный способ подавления — `ignore:`.
  Строки внутри литералов комментариями не считаются. Правка потребителя — в «Ломающих
  изменениях контракта».

- **Стенд дымового теста дашбордов.** `deploy/infra/monitoring.yml` поднимает Prometheus и Grafana
  (`make monitoring-up` / `make monitoring-down`), `make test-grafana` рендерит штатные дашборды
  настоящего модуля PromEx-фикстуры, загружает их в Grafana через API и отправляет каждый запрос
  панели в Prometheus `/api/v1/query`: HTTP 200 и `status: "success"` означают разобранный PromQL.
  Непустые серии стенд не проверяет — данные панелей появляются только у живого приложения,
  поэтому наличие данных остаётся приёмкой приложения. Тег `:grafana` исключён из обычного
  `mix test`; норма — `docs/rules/21-observability.md`, «Дашборды PromEx», и
  `docs/rules/app/21-observability.md`, «Выгрузки дашбордов». Правка потребителя не требуется.

- **Ожидание проекции по `wait:` — сгенерированные `awaited/3` и `awaited/4`.** `use
  Core.Es.Projection` генерирует рядом с `await/3` и `await/4` хелперы, которые сводят исход
  ожидания к тегу результата команды: `:projected` — проекция дождалась, `:accepted` — не ждали
  (`:none`) или не дождались (`:projection_timeout`, `:projection_rebuilding`). Тип —
  `Core.Es.Projection.awaited/0`. Рукописная копия `defp awaited/2` в usecase больше не нужна:
  `docs/rules/22-projections.md` и `docs/rules/app/10-architecture.md` велят звать сгенерированный
  хелпер, а `await/3` оставляет query-пути и тестам. Той же правкой сняты упоминания рукописного
  ожидания как пути команды в `19-testing.md`, `20-agreements.md`, `app/16-caching.md`,
  `app/19-testing.md` и `app/23-personal-data.md`. Правка потребителя: удалить приватный хелпер
  и заменить вызов на `<Проекция>.awaited(Agg, id, Keyword.fetch!(opts, :wait))`; версионный —
  `awaited(Agg, id, version, wait)`. Поведение и исходы команды не меняются, рукописный код
  продолжает собираться. Решение — ADR-0110.

- **Дерево кеша read-модели — `Core.Cache.ReadRepo.Supervisor`.** Один корень в
  `children/0` каталога read-модели поднимает Cachex фасада и подписчиков инвалидатора:
  `cache:` — фасад, `name:` — имя дерева (из него и топика строятся имена процессов),
  `invalidator:` — `module:`, `enabled:` (подчинённый тумблер), `subscriber_name:`, `instance:`,
  `reader:` и `subscriber:`. Дети — `rest_for_one`: Cachex под `cache/0` фасада, затем
  `Core.PubSub.MqSubscriberReliable.Supervisor`; читатель каждого топика — всегда
  `Core.Mq.Stream.Reader` с `initial_offset: {:stored, :next}`, поэтому инвалидатор на Kafka
  невозможен по построению. Курсор — `"<subscriber_name>.<instance>"`, `instance:` по умолчанию
  `node()` и обязательна без распределённого Erlang; символы вне `^[a-zA-Z0-9._-]+$` заменяются
  на `_`. `enabled: false` — `:ignore` и `info`, выключенный инвалидатор оставляет кеш на одном
  TTL. `start_link/1` проверяет опции при любом `enabled:` (`ArgumentError`), а при включённом
  корне — клиент Cachex, `Core.Config.cache!/1`, behaviour store и совпадение `cache()`
  инвалидатора с фасадом; `watch_list/1` и `stream_readers/1` отдают процессы дерева с учётом
  обоих тумблеров: с выключенным инвалидатором `watch_list/1` оставляет Cachex, а
  `stream_readers/1` пуст. Было: рукописный `<ReadRepo>.Supervisor` → стало:
  `{Core.Cache.ReadRepo.Supervisor, enabled: true, cache: <Cached>, name: <Cache>,
  invalidator: [module: <Invalidator>, enabled: true, subscriber_name: "…", instance: …,
  reader: [connection: …], subscriber: […]]}`.

- **Фасад кеша read-модели — `use Core.Cache.ReadRepo`.** Одна строка объявляет
  `<ReadRepo>.Cached`: фасад реализует behaviour `<ReadRepo>`, поэтому подмена реализации
  в `Core.Config.repo!/1` не меняет usecases. Через кеш идёт только `get/4` при
  `version == :current` и `opts` из безопасного списка (`:store`, `:timeout`, `:log`,
  `:telemetry_options`); `%Version{}`, прочие методы и опции, меняющие данные (`prefix:`),
  делегируются в store. `not_found` и любая `{:error, _}` store не кешируются, исключение,
  `throw` и `exit` долетают тем же видом со стектрейсом, недоступный кеш читается мимо кеша
  с исходом `:cache_error`, исходы уходят в `Core.Cache.Telemetry`. Конфиг — app-env
  потребителя: `config :project, <ReadRepo>.Cached, store: <ReadRepo>.Pg, ttl_ms: 300_000`
  (читает `Core.Config.cache!/1`; `ttl_ms` обязателен). Гонку инвалидации закрывают
  маркерные поколения: в том же кеше лежат токены `{:epoch, Фасад}` и `{:gen, Фасад, id}`,
  значение несёт `{epoch, gen, value}` и сверяется с текущими маркерами на попадании и
  после промаха; несовпадение — повтор чтения, второе — прямой store без записи.
  `invalidate/1` гасит id во всех ACL-скоупах (значения скоупов доживают до TTL, но
  недоступны), `invalidate_all/0` — весь кеш; обе — `Core.Result.unit()`, незапущенный
  кеш — `:ok`. Необязательная опция `scope: {Модуль, :function}` входит в ключ
  `{Фасад, id, scope}`. Было: рукописный `<ReadRepo>.Cached` с `Cachex` и своей разборкой
  ошибок → стало: `use Core.Cache.ReadRepo, behaviour: <ReadRepo>`.

- **Инвалидатор кеша read-модели — `use Core.Cache.Invalidator`.** Объявление
  `use Core.Cache.Invalidator, cache: <Cached>, topics: [{<Aggregate>.Outbox, policy: :id}, …]`
  генерирует подписчика, который по заголовкам записи outbox гасит кеш: по id из заголовка
  `aggr_id` (`policy: :id`, по умолчанию — Prim ID агрегата из кодека семейства) или целиком
  (`policy: :all`). Набор событий топика по умолчанию выводится из кодека семейства — `types/0`
  плюс старые теги `__es_upcasts__/0`, — поэтому переопубликованные события тоже инвалидируют;
  чужой тег пропускается без метрики и лога, `{Кодек, :функция}` сужает набор с проверкой
  подмножества на сборке. Битый `aggr_id` — `warning` и по `on_invalid_id:` (`:invalidate_all`
  по умолчанию) полный сброс либо `{:skip, :invalid_aggregate_id}`; отказ `invalidate/1` —
  попытка `invalidate_all/0`, её отказ — `{:error, %Error{}}` и повтор подписчика.
  Топик read-модели на проекции объявляет `await: <Проекция>`: инвалидация идёт не раньше, чем
  чекпоинт проекции догнал последнее событие потока, — иначе промах сразу после инвалидации
  прочитал бы старую строку и закешировал её на весь TTL. Ожидание ограничено
  `await_timeout_ms:` (по умолчанию 5 000 мс); его отказ (`:projection_timeout`,
  `:projection_rebuilding`) — `{:error, %Error{kind: :app, ns: :cache, code: :await_failed}}` с
  ошибкой ожидания в cause, без инвалидации и события `[:cache, :invalidation]`, подписчик
  повторяет сообщение.
  Незапущенный кеш — `:ok`. Исход инвалидации — новое событие `[:cache, :invalidation]`
  (`:invalidated` | `:cleared` | `:broken_id`) и счётчик `Core.Cache.PromEx`
  `invalidations_total` с метками `cache` и `result`; прямой вызов `invalidate/1` из usecase
  счётчик не трогает. Было: рукописный `<ReadRepo>.Invalidator` с локальным списком строк
  событий → стало: `use Core.Cache.Invalidator, cache: <Cached>, topics: [...]`.

- **`Core.Mq.Stream.Reader`: старт `{:stored, :first | :next | :last}`.** Сохранённый offset
  продолжает чтение с `offset + 1`, а без него подписка идёт с запасной позиции; `:stored`
  остаётся синонимом `{:stored, :first}`, обратная совместимость не меняется. Запасная позиция
  применяется на каждой подписке, пока offset не сохранён, поэтому окно потери — от старта или
  переподключения до первого `commit/1`; у курсора, которому история не нужна (`{:stored, :next}`),
  его закрывает TTL потребителя. Правка потребителя не требуется: новую форму задают явно.

- **Плейсхолдеры потребительского свода: `Project` и `ProjectApp`.** Активные примеры
  `docs/rules/**`, `README.md`, `CONTEXT.md` и moduledoc `lib/**` называют приложение `Project`,
  композиционный корень — `ProjectApp`; `rules_lint` принимает эти корни. `Project` — namespace
  приложения, границей не является; `ProjectApp` — независимая граница корня, а `Project.Codec`,
  `Project.Infra`, `Project.Authz` и `Project.Domain.<BC>` остаются отдельными top-level Boundary.
  Соответствие:

  | Было | Стало |
  |---|---|
  | `MyApp` | `Project` |
  | `:my_app` | `:project` |
  | `MyAppApp` | `ProjectApp` |
  | `my_app_app` | `project_app` |
  | `MyAppWeb` | `ProjectWeb` |
  | `my_app_web` | `project_web` |
  | `MyAppIngest` | `ProjectIngest` |
  | `my_app_ingest` | `project_ingest` |
  | `MyAppTest` | `ProjectTest` |
  | `my_app_test` | `project_test` |

  Переименование модулей реального потребителя не требуется: заменены только плейсхолдеры
  документации и примеров, код приложения и его namespace не меняются. Норма —
  `docs/rules/00-index.md`, «Плейсхолдеры».

- **Нейтральная доставка свода: `AGENTS.md` и `.agents/skills`.** Единственный вход для
  агента — `AGENTS.md`, канон скиллов — `.agents/skills/**`; `CLAUDE.md` удалён,
  вендор-специфичные файлы инструкций запрещены и ловятся `make rules-check`. Правка
  потребителя: свои скиллы — под `.agents/skills/<тема>/SKILL.md`, его ищет
  `rules_lint --consumer`; было `.claude/skills/<тема>/SKILL.md` → стало
  `.agents/skills/<тема>/SKILL.md`; путь, по которому скиллы ищет конкретный инструмент,
  настраивается вне репозитория. Код потребителя не меняется. Норма —
  `docs/rules/00-index.md`, «Доставка: скиллы»; решение — ADR-0106.

- **`Core.Transact` — аннотация `@transact` над `def` и `defp`.** `use Core.Transact` ставит
  атрибут; тело функции исполняется в транзакции команды `Core.Es.Transact.run/2` с повтором после
  отказа хранилища (`source: :storage`). `@transact []` — дефолт, `retries:` и `dao:` — опции
  runtime; значение проверяется на сборке той же схемой. Работает для event-sourced и state-stored
  агрегатов; порядок слоёв — `Core.Options` → `Core.Otel.Span` → `Core.Transact`. Правка
  потребителя не требуется: ручной `run/2` остаётся допустимым (`MAY`), а `@transact`
  предпочтителен (`SHOULD`); обёртка всего тела через `bind` MUST NOT — место занимает
  аннотация. Нормы — `docs/rules/13-repos.md`, «Аннотация `@transact` (`Core.Transact`)»,
  `docs/rules/20-agreements.md`, «Вложенные колбэки: `bind`», и
  `docs/rules/app/13-repos.md`, «Повтор после отказа записи».

- **`Core.Otel.Span` — аннотация `@span` над `def` и `defp`.** `use Core.Otel.Span` ставит
  атрибут; `@span "name"` задаёт имя, `@span [name:, kind:, attributes:]` — опции, `@span []` —
  дефолт с именем `<Модуль>.<функция>/<арность>`. Scope — модуль функции, атрибуты статические,
  kind по умолчанию `:internal`. Исключение и `%Core.Error{kind: :app}` записываются на span,
  доменный отказ статус не меняет. `defmacro`, `defdelegate` и `defguard` не поддерживаются.
  Правка потребителя не требуется; ручные `Core.Otel.span/3` можно оставить или заменить
  аннотацией.

- **`len:` у `Core.Prim.String` и `exact:` у `Core.Prim.Integer` / `Core.Prim.Decimal`.**
  Опции точной длины строки и точного значения числа: литерал или выражение (`len: @len`,
  `exact: @value`), не сочетаются с явными границами. У `Decimal` `exact:` проверяется на
  конечность и укладывание в `scale:`.

- **Дашборды: штатный набор, `dashboard_refresh` и `surplus/2`.** `Core.PromEx.Dashboards.standard/0`
  называет штатные дашборды PromEx; `migrate_graph_panels/1` — публичная миграция
  панелей `graph` в `timeseries` для legacy-дашборда. `dashboard_refresh` в `dashboard_assigns/0`
  задаёт `refresh` дашбордов подсистем (умолчание `"15s"` вместо `"5s"`); штатные дашборды несут
  `refresh` upstream. `surplus/2` /
  `assert_no_surplus!/2` находят выгрузку, оставшуюся после смены `plugins/0`. В дашбордах
  подсистем: панель `Reader pending age` (`mq`), stat «Container memory (anon)» на
  `memory_anon_bytes` (`container`), секция Personal — вызовы хранилища ключей, исходы расшифровки и
  p95 (`es`).
- `Core.View` порождает `@type write_t :: t()`: тип записи read-модели совпадает с типом чтения —
  ПДн-мест у View нет. Поле `entity: View` в спеке полей получает тип записи
  `View.write_t()`, а не ссылку на несуществующий тип.
- **Видимое семейство Prim-вариантов (`union:`) — лист по варианту в сведениях события.** Значение
  видимого `union:`-поля с вариантом-Prim (`Core.Labels.Text`, `Core.Labels.ID` или plain-вид)
  выходит листом по спеке модуля варианта; вариант-struct — группой, как раньше. Было —
  `UndefinedFunctionError` на первом таком значении; стало — лист, а id варианта попадает в словарь
  ссылок. Wire сведений не меняется: новых видов нет, значение — результат `Labels.Text` /
  `Labels.ID` или Prim как есть. Правка потребителя не требуется; скрытое поле-семейство можно
  сделать видимым.
- **`Core.Es.Personal.State.dump/1` / `load/1` — уничтоженное значение в state-stored строке.**
  Рекурсивно заменяет `%Core.Es.Personal.Destroyed{}` маркером `{"$pd": null}` и обратно; живое ПДн
  остаётся открытым, хранилище ключей не зовётся. Ключ `$pd` в state-stored строке зарезервирован.
  Потребителю, хранившему уничтоженное значение своей функцией, — заменить её этими двумя.
- **`dao:` у `Core.Es.Transact.run/2` и `Core.Es.Store.append/5`.** Транзакция команды и запись
  пачки идут на явно заданном репозитории, по умолчанию — `Core.Config.dao/0`, прочитанный в
  рантайме вызова. `Transact.run/2` проверяет «вне транзакции» по тому же `dao`; процесс
  агрегата передаёт `dao:` из конфигурации реализации репозитория (`__es_read_cfg__/0`), поэтому
  потребителю задавать его на вызове не нужно. Правка потребителя не требуется.
- **`to_wire_page/2` — страница событий → wire одним вызовом.** Генерируется `use Core.Web.Event`
  в обоих профилях (`labels: true` и без подписей): `to_wire_page(%Core.Pagination.Result{},
  %Core.Context{})` → `Core.Result.t(Core.Pagination.Result.t(...))` со страницей wire-элементов.
  Словарь ссылок (`Core.Labels.Refs.get/2`), когда он нужен профилю, собирается со всей страницы
  один раз, `total` и порядок сохраняются, отказ резолвера — итог функции. Профиль без подписей и
  без `user_ref:` словарь не читает. Правка потребителя не требуется; было — `Refs.get(page,
  context)` и `Response.page_data(page, &to_wire(&1, refs))` в usecase, стало —
  `Response.page_data(to_wire_page(page, context), & &1)`; конверт по-прежнему
  `Response.page_data/2`.
- **`Core.Repo.Pg.Config` и `Core.Es.Store.Write.Plan` — публичные структуры конфигурации
  записи.** Форма конфигурации репозитория и данные записи пачки событий заданы `@enforce_keys`,
  поэтому опечатка в ключе — ошибка сборки, а не тихий пропуск поведения. Типы
  `t:Core.Repo.Pg.Config.t/0` и `t:Core.Es.Store.Write.Plan.t/0` заменяют прежние `map()` /
  `t:path/0` в спеках.
- **Тип `key_reservations` у `Core.Es.Aggregate.Repo.Pg.Config.t/0` — объявления ключей.** Поле
  было объявлено `[module()]`, а builder репозитория кладёт в него
  `Core.Es.KeyReservation.declaration()` (карты `%{module:, scope:, …}`): struct конфигурации,
  собранный `use Core.Es.Aggregate.Repo.Pg` на компиляции, был для Dialyzer невозможен. У
  потребителя, объявившего `key_reservations:`, репозиторий и всё за его вызовами теряли тип —
  `no_return` и недостижимые ветки. Правка потребителя не требуется; было — предупреждения
  Dialyzer у репозитория с резервом ключа, стало — их нет.
- **`persist/2,3` — одна точка переопределения записи репозитория.** `save/2,3` делегирует в
  `persist`, а тот решает «insert или update» и зовёт модульные `insert`/`update`: модуль,
  переопределивший их, больше не обязан дублировать `save`. `StateStored` переопределяет только
  `persist`, оборачивая выбор транзакцией. Имя `persist/3` макрос занимает: собственный
  `persist` в модуле-потребителе переопределит точку выбора и станет реализацией `save`.
- **`Core.Outbox.Record.requeue/2` — возврат записи в очередь без снятия резервации.**
  Имя отделено от `Core.Outbox.Repo.release/2`: `requeue/2` переводит запись в `:new`, снимает
  `locked_until` и сохраняет токен аренды — строка ещё будет записана под прежней арендой,
  а `Repo.release/2` снимает резервацию с фехтованием по токену и обнуляет `lease_id`.
  `Record.release/2` остался `@deprecated`-делегатом на `requeue/2`. Правка потребителя не
  требуется; при желании убрать предупреждение — было `Record.release(record, at)`,
  стало `Record.requeue(record, at)`.
- **`snapshot/1` читателя — одна форма состояния для метрик.** `Core.Mq.ReaderReliable`
  объявляет необязательный колбэк `snapshot/1`: топик, длина буфера, остаток чанка, признак
  сообщения в работе и его возраст в секундах, признак подписки/аренды и `details` адаптера.
  Снимок реализуют stream-, Kafka- и DLQ-читатели; возраст сообщения в работе считает сам
  читатель, поэтому `Core.Mq.PromEx` не разбирает timestamp чанка. Общие gauge'и плагин читает
  из снимка; Kafka-ветка аренды и лагов осталась отдельной и читает `info/1` своей формы. Имена
  метрик, метки и агрегация по нодам не изменились.
- **Читатель MQ отдаёт метрики необязательным `metrics/1` — deprecated.** `Core.Mq.ReaderReliable`
  объявляет необязательный колбэк `metrics(handle)` — карту с `:topic` и числовыми значениями
  gauge'ей; его реализации помечены `@deprecated` вместе с `info/1` как источником метрик, но не
  удалены: удаление — отдельное ломающее изменение следующего выпуска. `Core.Mq.PromEx` их больше
  не зовёт, `info/1` остаётся диагностикой адаптера. Добавлены `metrics/1` у `Core.Mq.Dlq.Reader`,
  опция `dlq_readers:` плагина и `Core.PubSub.MqSubscriberReliable.Supervisor.dlq_readers/1`. Имена
  gauge'ей Kafka и stream не изменились, ломающих изменений нет.
- **`Core.Clock.Test.start/0` проверяет `config :core, clock:`.** Забытая строка конфигурации
  раньше означала тихий фолбэк на системное время и флейки-тесты вместо падения: было — `start/0`
  молча запускал сервер владения при любой конфигурации; стало — raise с текстом про недостающий
  ключ. Правка потребителя: добавить `config :core, clock: Core.Clock.Test` в `config/test.exs`,
  если её нет.
- **`Core.Union` — семейство вариантов в своём модуле.**
  `use Core.Union, variants: [{Модуль, "тег"} | {Модуль, {"тег", ключ: значение}} | {Модуль, [ключ: значение]}]`
  объявляет состав и адреса вариантов; полей вариант не объявляет: у декларативной структуры они
  берутся из `__core_fields__/0`, у Prim — это значение Prim, у типа с ручным Codec — колбэки
  `dump_variant/2` / `load_variant/3`. Порождаются `__core_variants__/0`, `types/0` и `variant/1`;
  `Core.Codec.Plugin, union: Family` берёт состав из реестра. Вариант-Prim (телефон/email)
  поддержан в тегированной форме; содержимое несёт ключ `content`. Было —
  `union: F, variants: [...]` в плагине; стало —
  `use Core.Union, variants: [...]` у `F` и `union: F` у плагина.
- **Общая декларация полей и интроспекция `__core_fields__/0`.** Декларация типа нормализуется в
  единый внутренний IR (`Core.Field`), метаданные поля обрабатывает реестр; Codec, нагрузка,
  подписи, View и ПДн-обходчик читают одну интроспекцию и не проверяют, каким `use` собран модуль.
  `@type t` и публичный API этим IR не расширяются.
- **`wire:` и `subject:` в структуре по полям.** Wire-ключ и субъект объявляет декларация типа;
  Codec-плагин читает их оттуда, второго источника нет. Было — `wire:`/`subject:` в структуре
  `CompileError`; стало — допустимы.
- **ПДн на любой глубине и тип чтения с уничтоженным значением.** `personal: true` у Prim делает
  ПДн-местом каждое его появление, у поля — всё значение; `entity:` обходится рекурсивно, `list:`
  и значения `map:` шифруются по месту, `set:` и ключ `map:` с ПДн-листом — целиком. Отдельный
  флаг `destroyable:` больше не нужен: тип чтения включает `Destroyed.t()` на каждом месте.
- **Нагрузка-Prim и нагрузка-сущность поддержаны ПДн-планом.** Нагрузка-Prim с `personal: true` —
  корневое место (`path: []`, сам payload); у нагрузки-сущности — ПДн-поля её декларации от корня
  payload.
- **State-stored строка хранит уничтоженное значение как `{"$pd": null}`** и читает его без
  обращения к хранилищу ключей; живое ПДн в mutable-строке остаётся открытым.
- **Все v7-Prim монотонны в пределах ноды.** `Core.Prim.UUID` с `version: 7` (`Outbox.ID`,
  `Outbox.LeaseID`, `Es.Event.ID`, `Es.Event.OperationID` и объявленные потребителем) выдаёт строго
  возрастающие значения: каждый следующий `new/0` больше предыдущего, в том числе внутри одной
  миллисекунды и после отката системных часов. Следствие для outbox: при равном `created_at`
  tiebreaker `id` соответствует порядку вставки. Схема, индексы и `order_by` очереди не менялись;
  глобальной и межнодовой монотонности нет. Правка потребителя не требуется.
- **`Core.DefAnnotation` — публичный движок аннотаций над `def` и `defp`.** Владелец объявляет
  атрибут через `install/3` в своём `__using__`; виды, на которых он принимает аннотацию,
  задаёт `kinds:` — литеральный непустой список без повторов из `:def` и `:defp`, по умолчанию
  `[:def]`; подмена `def`/`defp` в модуле общая, вид вне набора владельца — прозрачный
  pass-through, аннотация над ним — `CompileError`. `declare/1` один раз на функцию собирает
  состояние, `wrap/3` на каждую клаузу оборачивает тело; несколько аннотаций на функции
  вкладываются в порядке `use` — первый `use` даёт внешний слой. `defp` получает полную
  семантику `def` (клаузы, guards, умолчания, голова без тела, динамическая голова с телом);
  `@doc` над `defp` Elixir отбрасывает, владелец с `:defp` его не требует. `Core.Options`
  остаётся `[:def]` — поведение и тексты не меняются. `Core.DefAnnotation.Context` — контекст
  колбэков из пяти полей: `env` (окружение раскрытия), `call` (голова клаузы), `value` (значение
  атрибута), `function` (`{имя, арность}`) и `options` (опции `install/3`).
  `Core.DefAnnotation.Head` разбирает голову: `args/1` (аргументы без `when`, `\\` как написан),
  `guards/1` (конъюнкты `when`), `last_arg/1` (последний аргумент без `\\`) и `vars/1`
  (переменные паттернов без `_` и запиненных). Голова и домен функции остаются авторскими.

- **Уточнения в своде `app/10-architecture.md`.** `TagsCase` назван `Core.Es.Event.TagsCase`;
  Prim-профили и entity-фасады — полными именами `MyApp.Codec.Prim.{Internal,External}` и
  `MyApp.Codec.{Internal,External}`; «всё, что библиотека знает о приложении» заменено на
  «требует» — обязательные ключи лежат под `config :core`, подмены — под `:my_app`. Причина —
  сокращения не были именами модулей, а «знает» противоречило подменам. Правка кода потребителя
  не требуется.

- **Норма app-яруса: `load(Variant, wire)` принимает форму адреса семейства.** Уточнение
  `deps/core/docs/rules/app/11-domain.md`, «Кодек: по полям или ручной»: форма — та же, что у
  `dump(variant)`, включая форму без обёртки (дискриминатор рядом с полями), а не только
  тегированную. Причина — описание знало только тегированную форму, хотя адресов у семейства
  три. Правка кода потребителя не требуется: сгенерированная загрузка уже принимает
  форму своего адреса; ручной плагин с `load(Variant, поля)` переводится на `Core.Union`.

- **Свод приложения: уточнены каталоги ошибок и savepoint пакетной записи.** В
  `deps/core/docs/rules/app/12-errors.md` каталог агрегата описан как `ns/0` и обязательный
  `domain/3` (`domain/4` — текст на call site); обязательные коды репозиториев не считаются
  дублем библиотечных; область каталогов — `<Owner>.Errors`, включая `MyAppIngest.Errors`;
  разметка `sensitive:` / `personal:` и чек-лист сведены к ссылкам на `12-errors.md` и
  `23-personal-data.md`; пропуск строки с отвергнутым constraint идёт через
  `Core.Helper.Savepoint.run/2` — опции `mode: :savepoint` в API нет. Причина — прежний текст
  расходился с проверкой сборки (`domain/3`), областью каталогов, обязательными кодами
  репозиториев и API savepoint. Правка кода потребителя не требуется.

- **Проверка DI репозиториев в app-своде называет реальную команду.** В
  `deps/core/docs/rules/app/13-repos.md`, «DI», вместо несуществующей у потребителя цели
  `make boundary-check` указана
  `elixir deps/core/scripts/boundary_lint.exs --consumer lib test`. Правка кода потребителя не
  требуется.

- **Норма app-яруса: события и outbox — точные пути и ссылки.** Уточнения
  `deps/core/docs/rules/app/14-events-outbox.md`: у очереди нет своего каталога
  `lib/my_app_app/outbox/**` — опции собирает `MyAppApp.Application`; flush в одной транзакции
  ссылается на свод библиотеки; `reference_prefix` отдельного DLQ-writer'а относится к
  `Core.Mq.Stream.Writer`. Причина — примеры называли несуществующий каталог и опцию чужого
  writer'а. Правка кода потребителя не требуется.

- **Уточнения в `app/17-otp-concurrency.md`.** Пример `contexts/0` ставит `Orders` перед
  `Billing` (Billing реагирует на события Orders); порядок детей очереди outbox назван по
  построению дерева (соединение → writer и поллер каждого элемента → cleaner); ссылка ADR-0045
  записана путём `deps/core/docs/adr/…`; строки тумблера — «запущен» / «отключён» / «пропущен»;
  убрано упоминание `cache/0`; tunables кеша не отнесены к `runtime.exs` (TTL — compile-time
  `config.exs`, `16-caching.md`). Причина — пример и строки расходились с main 17 и кодом, а путь
  ADR не разрешался у потребителя. Правка кода потребителя не требуется.

- **Уточнение в `app/19-testing.md`: конфигурация очереди outbox в тестах.** Пример приведён к
  `deps/core/docs/rules/app/14-events-outbox.md`, «Конфигурация»: в `:test` runtime-блок очереди
  пропускается, а `config/test.exs` задаёт `enabled: false`; выключать очередь вычислением из
  `OUTBOX_ENABLED` в `config/runtime.exs` не нужно. Правка кода потребителя не требуется.

- **Уточнение в `app/20-agreements.md`.** Из описания исключений `Refactor.IoPuts` убрано
  неверное пояснение о том, как Credo сопоставляет пути; список путей задач релиза не изменился.
  Причина — Credo не сравнивает пути без `*`-префикса, а `Path.wildcard` раскрывает фигурные
  скобки. Правка кода потребителя не требуется.

- **App-ярус: наблюдаемость — алерты проекций и скрытие ПДн.** В
  `deps/core/docs/rules/app/21-observability.md` таблица алертов event sourcing дополнена
  `EsProjectionSignalLost` (пять алертов, а не четыре; условие — в
  `deps/core/docs/rules/22-projections.md`, «Эксплуатация»), скрытие значений в доп. данных
  службы учёта ошибок названо для Prim с `personal: true`, не только `sensitive: true`,
  а провайдеры `stream_readers:`, `kafka_readers:` и `sizes:` отделены от `watch_list/0`.
  Причина — число алертов расходилось с 22, ПДн скрывались только по `sensitive:`, а провайдеры
  были смешаны с `watch_list/0`. Правка кода потребителя не требуется.

- **Норма app-яруса: уточнены уничтожение ключа, резерв и вывод ПДн.** В
  `deps/core/docs/rules/app/23-personal-data.md` `by` берётся из `CurrentUser`, а из `%Context{}`
  библиотека читает операцию, сеанс и основание, но не автора; событие уничтожения ключа несёт
  автора и время, акт приложения — причину и категории; отсутствие clause `reservation/1` на
  событие уничтожения — предупреждение сборки модуля ключа, а не `CompileError`; `Inspect`
  библиотеки скрывает и ПДн-место декларации; уровни логов —
  `deps/core/docs/rules/20-agreements.md`, «Логирование (`Logger`)». Причина — описание
  приписывало библиотеке автора из `%Context{}` и журнал уничтожений, а отсутствие clause
  называло `CompileError`. Правка кода потребителя не требуется.

- **Уточнения в `app/15-web-api.md`: возвраты usecase, `wait:` и раскладка web.** Возвраты
  event-sourced usecase названы с `{:ok, ...}`, как в `app/10-architecture.md`, «Usecases»;
  `wait:` передаёт экшен команды с read-моделью (команда без неё опции не принимает);
  `Preference-Applied` для `respond-async, wait=0` — `respond-async, wait=0`; из раскладки убран
  устаревший `MyAppWeb.Response`; ссылки на уровень лога 401 и `%Ecto.Changeset{}` ведут в
  основной ярус. Причина — примеры расходились с `app/10` и `Core.Web.Prefer.applied/3`, а ссылки
  вели в чужой ярус. Правка кода потребителя не требуется.

- **Норма app-яруса: кеш read-модели — ACL-скоуп, метка и ПДн.** Уточнения
  `deps/core/docs/rules/app/16-caching.md`: `default_filters`, зависящие от `%Context{}`,
  допускаются только с ACL-скоупом в ключе; `invalidate/1` по id удаляет все ACL-скоупы этого
  id (было: «по идентификатору» без этой оговорки); метка `cache` — одна строка в
  `Core.Cache.Telemetry.emit_request/2` и в провайдере `sizes:`; TTL-кеш View с ПДн сверен с
  чисткой read-модели проекцией. Причина — норма спорила с собственной таблицей ACL,
  `@cache_name` не входил в контракт, указатели метрик ходили по кругу, а `invalidate/1` не
  покрывал ACL-скоупы. Если `invalidate/1` удалял точный `{Mod, id}`, дополнить его
  удалением скоупных ключей.

- **Уточнения в `app/18-migrations.md`: ратчет индексов, backfill резервов ключа, очередь.**
  Ратчет миграций описан в файле нормы: он пропускает индекс `concurrently: true` под
  `@disable_ddl_transaction` и индекс на таблице, созданной той же миграцией, а индекс без
  `concurrently` на существующей таблице — нарушение; ссылка `app/19-testing.md` ведёт в одну
  сторону. Backfill резервов ключа — исключение из запрета backfill в миграции
  (`app/13-repos.md`, «Уникальность без индекса состояния»). Таблица очереди названа несущей
  историческую нагрузку, а не append-only; норма о внешних ключах таблиц проекций осталась в
  `app/13-repos.md`. Причина — ссылка ратчета ходила по кругу, запрет backfill не исключал
  обязательные резервы ключа, очередь не append-only, а внешние ключи дублировали app/13.
  Правка кода потребителя не требуется.

- **Стандарт app-яруса: один владелец нормы и критерий общего набора библиотек.** В
  `deps/core/docs/rules/app/00-index.md` критерий «норма верна для любого приложения на
  `Core.*`» сужен до «любого приложения на `Core.*` с общим набором библиотек»; stack-specific
  нормы остаются MAY и не ослабляются. Полная норма «правило живёт на одном ярусе» осталась в
  `app/00-index.md`, «Три яруса свода»; в `docs/rules/00-index.md` — ссылка на неё. Причина —
  критерий «любое» не покрывал stack-specific MAY-нормы, а норма «один ярус» дублировалась.
  Правка кода потребителя не требуется.

- **Терминология app/11: «структура доменного типа» вместо `value object`.** В
  `deps/core/docs/rules/app/11-domain.md` и `deps/core/docs/rules/11-domain.md` доменный
  примитив назван «доменным примитивом», нагрузка события — «структурой доменного типа»;
  `CONTEXT.md` избегает `value object`. Правка кода потребителя не требуется.

- **App/13: `name:` проекции — ссылка на свод библиотеки.** В
  `deps/core/docs/rules/app/13-repos.md`, «Проекции read-модели», норма `name:` заменена ссылкой
  на `deps/core/docs/rules/22-projections.md`, «Объявление»; `ReadRepo MAY` остаётся в app/13,
  в `22-projections.md` — ссылка. Причина — норма дублировалась в двух ярусах и расходилась при
  правке одной копии. Правка кода потребителя не требуется.

- **App/14: источник тега — `tags:` кодека.** В `deps/core/docs/rules/app/14-events-outbox.md`
  «единственный источник тега — `@tag_by_mod`» заменено на `tags:` кодека событий агрегата
  (`@tag_by_mod` в примерах); та же формулировка — в `14-events-outbox.md` и `11-domain.md`.
  Причина — SSOT в коде — опция `tags:` кодека, а `@tag_by_mod` — имя атрибута в примерах.
  Правка кода потребителя не требуется.

- **Пример дерева outbox передаёт системную фабрику контекста, а декларации контекста —
  `dlq_readers/0`.** Пример `Core.Outbox.Supervisor` в `README.md` содержит
  `context_factory: &Project.ContextFactory.system/0`: доставка и cleaner собирают контекст от
  системной учётной записи, а не `&Context.new/0` (было: пример без опции → стало: с опцией).
  `<BC>.Supervision` MAY объявлять `dlq_readers/0` — провайдер `dlq_readers:` плагина
  `Core.Mq.PromEx` для DLQ-читателей дерева подписчиков; пример `plugins/0` в `README.md`
  получает `dlq_readers: {ProjectApp.PromEx.Mq, :dlq_readers, []}`, и gauge
  `mq_dlq_reader_pending` строится без собственной склейки списка у приложения. Нормы —
  `docs/rules/app/17-otp-concurrency.md`, «Объявления контекста»,
  `docs/rules/app/21-observability.md`, «Метрики».

- **Проверка `Core.Security.Secret.ensure_configured!/0` описана как условная.** `README.md` и
  `docs/rules/app/10-architecture.md` одинаково говорят: ключ и проверка — только приложению,
  использующему `Core.Security.Secret`; приложение без него секрет не настраивает и проверку не
  зовёт (было: вызов безусловной строкой в примере `start/2` → стало: под комментарием условия).
  Правка кода потребителя не требуется.

- **Runnable reference `reference/` — отдельное OTP-приложение `ProjectApp` профиля
  `app-crud`.** DAO, делегирующие миграции библиотечных таблиц, release-задачи, state-stored
  агрегат без событий с read-схемой над своей таблицей, тестовый overlay и `Project.Authz.Stub`.
  Обязательный `make reference-check` (входит в полный `make`) собирает приложение без
  optional-клиентов брокеров, гоняет линтеры раскладки и тесты, а `check.exs` проверяет
  чистую установку, ожидающую аддитивную миграцию, release rollback/requeue/republish,
  старт и остановку дерева процессов и сквозной сценарий `create → read → rename → read`
  на отдельной БД `project_reference_*`. Живой брокер для обычного прогона не нужен.

- **Runnable reference: профиль `app-es`.** `reference/` получил второй сценарий:
  event-sourced `Project.Domain.Orders.Order` с командой `Place`, событием `order.placed`,
  кодеком и outbox, реакцию `Project.Domain.Orders.Order.Reaction.*` на `orders` (state-stored
  `Shipment`), проекцию `Order.Projection` в `order_list` и read-after-write через `wait:` в
  `Order.Client.Usecases`. Цепочка «команда → событие/outbox → подписчик → проекция → чтение»
  проходит без живого брокера: доставку гонит `Core.Outbox.Test.drain/2` тем же списком
  подписчиков, что у компонента. Golden-фикстура `order.placed.json` и тесты
  `Core.Es.EventCompatCase` / `Core.Es.ProjectionCase` подключены; `check.exs` печатает id и
  время сценария. Правка кода потребителя не требуется.

- **Runnable reference: профиль `app-integration`.** Граница входа `ProjectIngest` с разбором
  JSON-формата внешней системы в доменные значения и вызовом usecases заказов, fake-читатель
  `ProjectTest.SourceReader`, исход отказа `{:reject, %Error{ns: :ingest}}` без маскировки под
  доменную ошибку агрегата; outbox и реакция — только в цепочке надёжной доставки, без живого
  брокера и публичного REST. DLQ-читатели заложены местом (`dlq_readers/0`).

- **`make reference-check` проверяет согласованность собранного приложения.** Относительный
  порядок ключевых детей `ProjectApp.Supervisor`, `Application.watch_list/0` только для
  запущенных процессов (PromEx — по тому же тумблеру, что старт), провайдеры `Core.*.PromEx` и
  списки тестовых подписчиков. `check.exs` печатает явный итог по профилям `app-crud`, `app-es`
  и `app-integration`.

- **Провайдеры `Core.Mq.PromEx` (`stream_readers:`, `kafka_readers:`, `dlq_readers:`)
  склеиваются из объявлений контекстов и деревьев `ProjectIngest`.** Читатели дерева реакции
  больше не выпадают из метрик: пример `plugins/0` и MFA-провайдеры `ProjectApp.PromEx.Mq`
  получают те же списки, что `watch_list/0` и деревья.

- **`make reference-check` проверяет ручной failover активного outbox-поллера.** Старый
  владелец остановлен, новый продолжил доставку без `requeue`, порядок сохранён, второй
  активный поллер не поднимается, RTO измерен и напечатан вместе с условиями. Fake writer
  `ProjectTest.OutboxWriter` в reference принимает пачку без живого брокера.

- **Runbook «Ручной failover поллера» в `app/14-events-outbox.md`.** Остановка старого
  владельца, запуск нового с `OUTBOX_ENABLED=true`, проверки `queue_counts/0`, порядка по
  `created_at, id` и RTO; условие перехода к lease/leader election при неприемлемом RTO или
  нарушении порядка. Reference измерил RTO 14–15 мс на локальной `project_reference_check`
  (6 записей, `batch_size: 2`, `idle_min_ms: 10`, `poll_interval_ms: 50`,
  `lock_duration_seconds: 1`); условия сценария — `reference/README.md`, «Failover outbox».

- **Runnable reference проверяет RabbitMQ Stream и Kafka под тегами `make reference-stream` и
  `make reference-kafka`.** Внешняя запись публикуется публичным адаптером, её читает живой
  читатель `ProjectIngest`, заказ проходит inline-проекцию и чтение. Обычный
  `make reference-check` по-прежнему не требует брокера и проверяет сборку без optional-клиентов.

- **Reference получил сценарий Postgres DLQ внешнего входа.** Отклонённая запись сохраняется в
  `mq_dlq` с причиной и позицией источника, возвращается release-задачей
  `ProjectApp.Release.dlq_requeue/1` и перечитывается тем же обработчиком в отдельном дереве
  `ProjectIngest.Dlq.Supervisor`; `ProjectIngest.Source.Supervisor` объявляет `dlq_readers/0`, и
  gauge `mq_dlq_reader_pending` публикуется через `dlq_readers:` плагина `Core.Mq.PromEx`.
  Тег `dlq` (`make reference-dlq`) повторяет сценарий на живом RabbitMQ Stream, обычный
  `make reference-check` остаётся детерминированным.

- **Профили приложения: `app-crud` по умолчанию, `app-es` не универсален.** Новый файл
  `docs/rules/app/24-profiles.md` публикует `app-crud`, `app-integration` и `app-es`, их
  обязательные и опциональные возможности и исполняемые сценарии; `app-crud` рекомендуется для
  нового небольшого приложения, event sourcing выбирается на агрегат. Было: полный профиль
  выглядел единственным поддерживаемым путём → стало: три профиля, `ProjectIngest` остаётся
  границей внешнего входа, а manifest, `core-kernel`, saga и leader election явно вне объёма.
  Решение — ADR-0108. `reference/README.md` дополнен ссылкой на норму, фазами `check.exs` и
  командами `make reference-check`, `reference-stream`, `reference-kafka`, `reference-dlq`.
  Правка кода потребителя не требуется; обязательных codemods нет.

- **Проверка выпуска и миграций сверены с reference.** `docs/agents/release-check.md` требует
  `make reference-check` до релиза (живой брокер — tagged-целями `reference-stream`,
  `reference-kafka`, `reference-dlq`), а `docs/rules/app/18-migrations.md` ссылается на его фазы
  чистой установки и ожидающей аддитивной миграции как на исполняемую проверку делегирующих и
  аддитивных миграций. Было: DDL-проверка только ручная → стало: обязательный прогон reference
  плюс ручная сверка по `CHANGELOG.md`. Правка кода потребителя не требуется.

- **Межполевая проверка структуры по полям — `validate:` и `Core.Struct.validate/1`.**
  `use Core.Struct, fields: […], validate: true` называет `validate/1`, `validate: :name` —
  `name/1`; проверка MAY быть `defp`, её наличие проверяет сборка. `Core.Struct.validate/1` —
  публичная точка исполнения: тип без проверки и `:ok` дают `{:ok, struct}`,
  `{:error, %Core.Error{}}` (включая `Error.many`) проходит как есть, другой возврат —
  `ArgumentError`. Декларативная загрузка Codec-плагина по полям зовёт проверку после всех полей,
  ошибка поля побеждает; `dump`, литерал `%S{}` и read-путь проверку не зовут. Нагрузка события
  `validate:` отвергает `CompileError`: событие — факт, правило проверяет `decide` до записи, а
  история чинится апкастом тега или миграцией строк. Норма — `docs/rules/11-domain.md` и
  `docs/rules/app/11-domain.md`; решение — ADR-0117.

- **Поле без wire — вид `typespec:` в структуре по полям.** Значение опции — AST типа: он
  попадает в `@type t` и `write_t` как есть, алиасы и локальные `@type` разрешает компилятор в
  модуле структуры (`@type state :: :online | :offline` выше `use`, поле
  `state: [typespec: state()]`), `optional: true` добавляет `| nil`. `default:` следует общим
  правилам (литерал, чистая функция Prim, атрибут модуля, вычисление один раз при сборке; `nil`
  только с `optional:`, секретный Prim — `CompileError`); сверка вида принимает любое значение —
  соответствие AST проверяет Dialyzer. `personal:` над полем `typespec:` и над поддеревом, где он
  встречается, — `CompileError`. Вид есть у структуры по полям и команды; нагрузка события,
  `Core.View`, Codec-плагин по полям и видимые подписи его отвергают, тип с таким полем не
  регистрируется в `types:` / `union:`. Норма — `docs/rules/11-domain.md`, «Структура по полям»,
  «Плагин по полям», «Нагрузка по полям», «Подписи полей»; решение — ADR-0118.

- **Аннотация `@savepoint` (`Core.DAO.Savepoint`).** `use Core.DAO.Savepoint` ставит движок
  `Core.DefAnnotation`: тело `def`/`defp` исполняется в SAVEPOINT внутри уже открытой транзакции
  (`Core.DAO.Savepoint.run/2`), и откат шага не роняет транзакцию соседних. Значение —
  литеральный keyword: `@savepoint []` (`dao` — `Core.Config.dao/0` в рантайме вызова) или
  `@savepoint dao: Project.Infra.DAO`; не-keyword, неизвестный ключ и неатомный `dao:` —
  `CompileError`. Аннотация ставится на шаг построчной обработки пачки, вместе с `@transact` —
  MUST NOT. Правка потребителя не требуется: ручной `Savepoint.run/2` остаётся равноправным.
  Норма — `docs/rules/13-repos.md`, «Аннотация `@savepoint` (`Core.DAO.Savepoint`)»; решение —
  ADR-0120.

### Изменения контракта макросов

- **Cachex — optional-зависимость; `Core.Cache.ensure_available!/0`.** `{:cachex, "~> 4.1",
  optional: true}` добавлен в `mix.exs`; `use Core.Cache.ReadRepo` на Cachex при компиляции не
  ссылается, модуль, зовущий Cachex, собран под `if Code.ensure_loaded?(Cachex)`, поэтому
  `make compile-no-optional` зелёный. Потребитель, объявивший фасад, добавляет `cachex` в свои
  `deps`; без клиента фасад компилируется и читает store мимо кеша. `Core.Cache.ensure_available!/0`
  поверх `Core.Mq.Client.ensure_available!/1` различает «клиента нет в сборке» и «библиотека
  собрана без него» — звать на старте дерева кеша или из `start/2`.

- **`__core_payload_role__/0` — порождаемая интроспекция роли нагрузки.**
  `use Core.Es.Event.Payload` и `use Core.Es.ValueChanged` объявляют атрибут роли и порождают
  `__core_payload_role__/0` (`:fields`); `Core.Es.Event.Payload.wire_payload?/1` читает роль, а не
  арность `new/N`. Роль — внутренний контракт классификации нагрузки: читать её в приложении не
  нужно. Модуль нагрузки MAY быть ещё открыт, когда роль читают на сборке; чтение зеркалит
  `Core.Field.introspect/1` (собранная функция, иначе атрибут собирающегося модуля).
- **`save` в `only:` требует `insert` и `update`.** Сгенерированный `save/2,3` выбирает между
  модульными `insert`/`update` через `persist`, поэтому behaviour без одной из веток — `CompileError`
  про `only:`. Правка потребителя: было `only: [:get, :save]`, стало
  `only: [:get, :insert, :update, :save]`; узкий актор без `insert` объявляет только `update`.
- **Скрытые хуки чтения у write-репозитория event-sourced агрегата убраны.** `use
  Core.Es.Aggregate.Repo.Pg` больше не генерирует `__es_get_at__/4` и `__es_get_many_at__/3`:
  чтение состояния на версии идёт одним внутренним движком библиотеки через `ReadRepo`.
  Публичные функции write-репозитория и его behaviour не изменились, потребителю править нечего.
  Если код звал хук напрямую — было `repo.__es_get_at__(id, version, context)`, стало
  `<Aggregate>.<Purpose>.ReadRepo.Pg.get_at(id, version, context)`.
- **`use Core.Codec.Plugin` принимает только `types:`.** `fields:` и `variants:` удалены —
  неизвестная опция даёт `CompileError`. Тип объявляется декларацией (`use Core.Struct`,
  `use Core.Es.Event.Payload`, `use Core.Es.ValueChanged`), плагин регистрирует его в `types:`;
  тип без декларации требует ручных `dump/2` / `load/3` (и `redump_spec/1` для пере-дампа).
  Декларативный тип MUST быть собран выше `use` плагина, в том числе в том же файле. Ручная клауза
  на декларативный тип, вариант или семейство с выведенной загрузкой — `CompileError` «never
  match». Было `use Core.Codec.Plugin, fields: [{T, a: [prim: P]}]`; стало `use Core.Struct,
  fields: [a: [prim: P]]` у `T` и `use Core.Codec.Plugin, types: [T]`.
- **`use Core.View` разбирает поля общим конструктором и порождает `__core_fields__/0`.**
  Поведение не меняется: виды `view:` / `form:` / `jsonb:`, keyword `new/1`, тотальный dump;
  `personal:` / `subject:` / `destroyable:` по-прежнему `CompileError` текстами роли.
- **`use Core.Labels.Fields` берёт вид полей декларативного типа из `__core_fields__/0`, а не из
  ролевых атрибутов.** `fields:` остаётся только у ручного `defstruct`; `value:` рядом с `change:`
  у декларативного типа — `CompileError` (вид значения задаёт сама декларация); повторная спека
  полей у декларативного типа даёт один текст для всех хостов. Было — отдельные тексты у нагрузки
  события и структуры; стало — «спека поля и у декларативного типа — вид поля задаёт его `use`».
- **`Core.Es.Event.Payload` и `Core.Es.ValueChanged` строятся из общей декларации.** Порождаются
  `@type t`, `@type write_t`, позиционный `new/N` и `Inspect` по местам; `__core_fields__/0`
  заменяет `__es_payload_fields__/0` и `__es_value_changed__/0`. `default:` у нагрузки —
  `CompileError`; непрозрачный тип — обязательный `personal: true/false`.
- **`use Core.Options` ставит `Core.DefAnnotation` и его атрибуты.** Вместо собственных
  `@on_definition` / `@before_compile` и подменного `def` аннотацию ведёт движок; он занимает
  `@core_def_annotations` и `@core_def_annotation_state`, схема остаётся в `@opts_schema`.
  Движок подменяет в модуле и `defp` — прозрачно: `@opts_schema` его не принимает, тексты
  отказов прежние. Публичный API `docs/1`, `validate!/3`, `unique!/4` и поведение вызовов
  не изменились.
- **Порт доступа: `extra_ns:` и операции `check_access` — атом или список атомов.**
  Одиночная операция и одно дополнительное пространство — частый случай, и обёртка
  `~w(...)a` или `[...]` ради одного элемента избыточна; форма-список остаётся для нескольких,
  а пустой список — ошибка: вызов без операций не проверяет ничего.
  `use Project.Authz` принимает `extra_ns: :order_files` наравне с `extra_ns: [:order_files]`,
  `check_access` — `:update` наравне с `~w(update)a`; макрос нормализует обе формы в список до
  сверки с оглавлением и вызова `check/4`, поэтому поведение реализации и реестр не меняются.
  Было: только список → стало: атом или непустой список; пустой список теперь ошибка, а не
  проверка без операций. Вызовы с операциями не меняются; в порту потребителя проверка пустого
  списка добавляется к сверке операций (`docs/rules/app/10-architecture.md`, «Проверка доступа»).

- **`use Core.Struct` принимает `validate:`.** `true` — `validate/1`, атом (кроме `false` и
  `nil`) — `name/1`, иное значение и отсутствие названной функции — `CompileError` с префиксом
  `Struct: validate:`. Новые `CompileError`: `validate:` у `use Core.Es.Event.Payload` и нагрузка
  с `__core_validate__/1` у `use Core.Es.Event` — событие факт, правило проверяет `decide` до
  записи, а история чинится апкастом тега или миграцией строк. Было: инвариант в фабрике и его
  копия в ручном плагине ради загрузки → стало: `validate:` у типа, фабрика зовёт
  `Core.Struct.validate/1`, загрузка проверяет сама.

- **`use Core.Struct` — вид поля `typespec:`.** Значение — AST типа, в `@type t` и `write_t`
  уходит как есть; `default:` и `optional:` — общие правила. Вид входит в allowlist только
  структуры по полям, поэтому команда (`use Core.Es.Cmd`) его принимает. Новые `CompileError`:
  `personal:` над полем и поддеревом с ним (в любой глубине спеки); `typespec:` в
  `Core.Es.Event.Payload` и `Core.View`; регистрация типа с таким полем в `types:` / `union:` и
  ссылка `entity:` на него — с именами типа и поля; видимая подпись в `use Core.Labels.Fields` —
  с подсказкой `:hidden` (скрытая допустима). Было: ради одного поля ручные `defstruct`,
  `@type t` и ручной кодек → стало: `typespec:` у поля, тип не регистрируется в плагине по
  полям и не участвует в wire.

- **Команда с `typespec:` получает структурный `t()`.** `use Core.Struct` для команды строит `t`
  через `write_struct_type/2` только при наличии поля `typespec:`: иначе AST вида и форма
  остальных полей в тип команды не попадали бы. `write_t() :: t()` остаётся; команды без
  `typespec:` не меняются — их `t` прежний (`t() :: t()` без ПДн-мест, проекция записи с ними).
  У типа с `typespec:` без ПДн-мест `write_t()` тоже становится структурной проекцией записи
  (было `t()`), у типа без `typespec:` — прежняя ссылка на `t()`. Код потребителя не правится,
  но Dialyzer теперь видит поля такой команды и может выдать предупреждения о неверной сборке.

## 0.18.0

### Ломающие изменения контракта

- **Топик без поллера — ошибка конфигурации, а не отложенная доставка.** Свод приложения обещал,
  что записи outbox выключенного транспорта и выключенной очереди копятся в `pending` и уходят в
  брокер после включения, а дерево `Core.Outbox.Supervisor` при выключенном единственном
  транспорте (`pollers: []` при `enabled: true`) отказывало старту `ArgumentError`. Код дерева не
  меняется: отказ остаётся, обещание снято (ADR-0093). В prod тумблер транспорта, чьи топики пишет
  outbox, MUST быть включён; `OUTBOX_ENABLED=false` штатен только на инстансах без поллера, а на
  всех инстансах prod — ошибка конфигурации. Полнота разбиения на старте по-прежнему не
  проверяется: топик вне фильтров поллеров ловит алерт `OutboxOldestNewHigh`
  (`docs/rules/app/17-otp-concurrency.md`, «Готовое дерево без корня»). Правка потребителя: было —
  выключение транспорта или очереди в prod откладывало доставку, стало — в prod транспорт и очередь
  на инстансе поллера включены; `@doc`, обещающий ожидание записей, правится.

### Новое

- **Состояние event-sourced агрегата на версии — пара модулей read-пути.** Копию агрегата (или его
  полей) на момент события больше не нужно держать рядом с документом: адрес версии `{id, N}`
  читается `get_at(id, %Version{}, context)` → `Result.t(View.t())`, а пакет адресов —
  `get_many_at([{id, %Version{}}], context)` → `Result.t([View.t()])` в порядке пар: поток каждого
  id читается один раз до наибольшей версии его пар, разные версии одного id и повтор пары
  разрешены, `[]` — `{:ok, []}` без запросов. Пара — `use
  Core.Es.Aggregate.ReadRepo` (`repo:` — behaviour write-репозитория, `view:` — `Core.View`) и `use
  Core.Es.Aggregate.ReadRepo.Pg` (`behaviour:`, `to_view:` — захват `%Agg{} → %View{}`); реализация
  write-репозитория резолвится по конвенции `<Behaviour>.Pg` и на компиляции проверяется на
  `__es_get_at__/4` / `__es_get_many_at__/3` — иначе `CompileError`. Состояние сворачивается до версии
  включительно: снапшот не выше `N` — начало свёртки, снапшот новее `N` пропускается и поток
  читается с начала; чтение снапшоты не пишет и не затирает свежий снапшот старым, а зашифрованный
  снапшот агрегата с ПДн читается как у `get` — уничтоженное значение остаётся уничтоженным.
  Наружу уходит только `%View{}`;
  `:current` — `FunctionClauseError`. Версия за головой потока или пустой поток —
  `:version_mismatch` с detail `%{aggregate_id, expected, actual, source: :address}`, у
  `get_many_at` — одна ошибка со списком detail в порядке пар: `Es.Transact` его не повторяет.
  `[:es, :aggregate, :load]` и `[:es, :aggregate, :fold]` помечают чтение
  `op: :get_at` / `:get_many_at`. Норма — `docs/rules/13-repos.md`, «Состояние на версии». Правка
  потребителя:
  было — в документе лежала копия полей агрегата на момент события, стало — хранится `{id,
  version}`, а usecase читает `%View{}` через `<Aggregate>.<Purpose>.ReadRepo.Pg.get_at/4` или
  `get_many_at/3` для списка адресов.

### Изменения контракта макросов

- **`destroyable: true` у поля `use Core.Struct`.** Поле состояния event-sourced агрегата, куда
  `evolve/2` кладёт значение поля нагрузки с `subject:`, после уничтожения ключа субъекта держит
  `%Core.Es.Personal.Destroyed{}`, а `@type t` структуры по полям его не допускал: тип состояния врал,
  и клауза `decide/2` с `%Destroyed{}` выглядела для Dialyzer недостижимой. Теперь `destroyable: true`
  добавляет к типу места `| Core.Es.Personal.Destroyed.t()` (с `optional: true` — ещё `| nil`). Опция
  ставится у поля любого вида, у спеки элемента `list:` и у спеки значения `map:`; у элемента `set:`,
  у ключа `map:` и значение не `true` — `CompileError` `Struct: fields: <поле>: …`. Codec-плагин по
  полям, нагрузка события и `Core.View` опцию не принимают (`CompileError`), плагин при сверке со
  структурой её не сравнивает — повторять её в плагине не нужно (ADR-0092). Норма — каждое такое
  место объявляется `destroyable: true` (`docs/rules/23-personal-data.md`, «Уничтоженное
  ПДн-значение»). Команда (`use Core.Es.Cmd`) по полям с уничтожаемым полем не собирается —
  `CompileError` `Es.Cmd: <команда>: <путь до поля>: destroyable: …`, в том числе когда поле
  объявлено у сущности `entity:`, собранной `Core.Struct`, в значении команды на любой глубине (через
  `list:`, `set:`, `map:`, `entity:`; варианты `union:` и ручной struct не обходятся): уничтоженное
  значение не записывается, и сущность с уничтожаемым полем в команду не вкладывается. Правка
  потребителя — у состояния с полем, куда свёртка кладёт ПДн-значение: было `holder: [prim: Holder,
  optional: true]`, стало `holder: [prim: Holder, optional: true, destroyable: true]`; у элемента —
  было `holders: [list: [prim: Holder]]`, стало `holders: [list: [prim: Holder, destroyable: true]]`.
- **`events:` у `use Core.Struct`: state-stored агрегат объявляется структурой по полям целиком.**
  Поле накопленных событий в языке полей не выражалось, поэтому state-stored агрегат писал
  `@enforce_keys`, `defstruct` и `@type t` руками — тремя частями, которые расходятся. Теперь
  `use Core.Struct, events: Role.Event` (модуль `use Core.Es.Event.Family`, литерал) порождает поле
  `events` с типом `Core.Es.Events.t(Role.Event.t())` и значением по умолчанию
  `Core.Es.Events.new()`: ключ при сборке `%Role{}` можно не указывать. Поле в спеку не входит:
  плагин по полям и подписи `use Core.Labels.Fields` его не видят — решение о нём не объявляется,
  подпись на нём (и `:hidden`) — `CompileError` `Labels.Fields <агрегат>: подпись поля событий …`.
  `CompileError`: `events:` не семейство событий (`Struct: events: …`), поле `events` в `fields:`
  рядом с `events:` (`Struct: fields: events: …`), `events:` у состояния event-sourced агрегата
  (`Es.Aggregate: <агрегат>: events: …`) и у команды (`Es.Cmd: <команда>: events: …`).
  `use Core.Repo.Pg.StateStored` с `entity:`, собранным `Core.Struct`, требует `events:` с
  семейством кодека `event_codec:` — иначе `CompileError` `Repo.Pg.StateStored: entity: …`; агрегат
  с ручным `defstruct` не проверяется и собирается как раньше (ADR-0092).
  - Правка потребителя у state-stored агрегата на ручном `defstruct` — по желанию: было
    `@enforce_keys ~w(id version name events)a`, `defstruct @enforce_keys` и
    `@type t :: %__MODULE__{id: Role.ID.t(), version: Version.t(), name: Role.Name.t(),
    events: Es.Events.t()}`, стало `use Core.Struct, fields: [id: [prim: Role.ID], version:
    [prim: Version], name: [prim: Role.Name]], events: Role.Event`; `events: Es.Events.new()` в
    `to_entity` схемы можно опустить, а `events: :hidden` в `labels:` подписей — убрать.
  - У агрегата `entity:`, уже собранного `use Core.Struct` без `events:`, правка обязательна —
    репозиторий без неё не собирается: было `events: [list: [union: Role.Event], default: []]` в
    `fields:`, стало `events: Role.Event` в `use`; `events: :hidden` в `labels:` подписей —
    убрать.

## 0.17.1

### Новое

- **`layout_lint.exs` больше не падает на переменной с именем `quote`.** Сбор вызовов для проверки
  блока приватного (0.17.0, «`layout_lint.exs` проверяет блок приватного по его вызывающим»)
  принимал переменную `quote` за форму `quote`, и `make layout-check` (у потребителя —
  `deps/core/scripts/layout_lint.exs`) падал `Protocol.UndefinedError`, не проверив ни одного файла.
  Теперь переменная — не вызов, и проверка идёт как обычно. Правка потребителя: нет.

## 0.17.0

### Ломающие изменения контракта

- **Функции со схемой опций отклоняют неизвестный ключ и значение не того типа `ArgumentError`.**
  Опции функции переводятся на схему (`use Core.Options`, пункт «Новое»): ключ вне схемы, который
  раньше молча давал умолчание, и значение не того типа теперь отклоняются до входа в тело. Класс
  исключения прежний — `ArgumentError`, текст — `"<Mod.fun/n>: <сообщение NimbleOptions>"` вместо
  текста `Keyword.validate!` или ручной проверки. Функции:
  - `Core.Es.Projection.run_once/2` — неизвестный ключ отклонялся и раньше; теперь `batch_size:` не
    положительное целое — тоже `ArgumentError`, раньше значение уходило в пачку.
  - `Core.Es.Transact.run/2`, `Core.Es.Transact.run_counted/2` — неизвестный ключ и `retries:` не
    положительное целое отклонялись и раньше; меняется только текст: вместо
    `"Es.Transact: опция :retries — ожидается положительное целое…"` —
    `"Core.Es.Transact.run/2: invalid value for :retries option: expected positive integer…"`
    (у `run_counted/2` — префикс `Core.Es.Transact.run_counted/2:`).
  - `Core.Es.Store.append/5` — неизвестный ключ отклонялся и раньше, кроме пустой пачки: теперь
    опции проверяются и у неё, а `continuous?:` не `boolean` — тоже `ArgumentError`.
  - `Core.Es.Personal.KeyStore.Pg.rewrap/1` — неизвестный ключ отклонялся и раньше; `batch_size:`
    не положительное целое и `on_batch:` не функция одного аргумента — `ArgumentError` вместо
    `FunctionClauseError`.
  - `Core.Es.Aggregate.Test.given/3`, `Core.Es.Personal.Test.key_destroyed/2` — неизвестный ключ
    отклонялся и раньше; теперь нет `by:` или `at:` — тоже `ArgumentError` (было — `KeyError`), и
    `at:` не `Core.Es.Event.At` — `ArgumentError` до сборки события (было — у `key_destroyed/2`
    `FunctionClauseError`, у `given/3` отказ конструктора события, а при пустом `results` — молча).
    Правка: `assert_raise KeyError` / `FunctionClauseError` на такую опцию — `assert_raise ArgumentError`.
  - `Core.DurationParser.parse/3`, `to_duration/2`, `to_timeout/2` и их bang-варианты (опции
    передаются в safe-функцию) — неизвестный ключ отклонялся и раньше; неизвестная политика
    `rounding:` теперь `ArgumentError`, а не `FunctionClauseError`.
  - `Core.Cgroup.memory_current/1`, `memory_anon/1`, `memory_max/1` — каждая принимает только свой
    явный путь (`current_path:` / `stat_path:` / `max_path:`) и `mount_point:` /
    `self_cgroup_path:`; путь соседней функции — `ArgumentError`. `Core.Cgroup.PromEx` раздаёт
    функциям их пути сам.
  - `Core.Helper.Lock.advisory_xact!/3`, `with_advisory!/4` (`lock_timeout:` строкой, `timeout:`)
    и `try_advisory_xact/3` (только `timeout:`: блокировку она не ждёт).
  - `Core.Helper.Keys.camelize/2`, `snakify/2` (`except:` — список atom или строк).
  - `Core.Mq.Stream.Credentials.new/1`: ключ вне `host` / `port` / `vhost` / `username` /
    `password` — `ArgumentError`. Настройки соединения рядом с ними (`lazy:`) вынимаются до вызова
    `new/1`: `{lazy, creds} = Keyword.pop!(env, :lazy)` → `Credentials.new(creds)`. `from_env/2`
    чужие ключи секции не отклоняет: берёт из неё только эти пять, правка у её вызывающих не нужна.
    Значения проверяются у обеих: `host` / `vhost` / `username` / `password` — строки, `port` —
    положительное целое; charlist и `nil` (`System.get_env/1` без переменной) раньше уходили в
    struct, теперь — `ArgumentError`. Пароль не строкой отклоняется без значения в тексте.
  - `Core.Web.ErrorMapper.map/2`, `unauthorized/1`, `critical/1`, `by_status/2`, `cast_errors/2` —
    у каждой функции свой состав ключей (`docs/rules/10-architecture.md`, «Граница HTTP»), и общий
    список опций маппера приложения, переданный целиком, теперь отклоняется: `auth_codes:` — у
    `unauthorized/1`, `critical/1`, `by_status/2`; `error_id:` и `critical_message:` — у
    `unauthorized/1`; всё, кроме `invalid_params_message:`, — у `cast_errors/2`. Было:
    `critical(mapper_opts)`, стало: `critical(Keyword.take(mapper_opts, [:critical_message]))`.
    Тип: `auth_codes:` не список атомов (в том числе `MapSet`), `*_message:` не строка, `error_id:`
    не строка и не `nil` — `ArgumentError`, раньше `error_id:` иного типа давал `CaseClauseError` на
    строке 500.
  - `Core.Web.Params.page/2` — `limit_default:` не положительное целое и `offset_default:` не
    неотрицательное целое — `ArgumentError`; раньше строка (`"20"`) разбиралась, а значение вне
    границ давало доменную ошибку разбора страницы. Было: `limit_default: "20"`, стало:
    `limit_default: 20`.
  - `Core.Otel.Messaging.create/4` — `attributes:` с ключами-атомами — `ArgumentError`, раньше
    уходили в span: имена атрибутов — строки (`Core.Otel.attributes/0`).
  - `Core.Otel.span/3`, `root_span/3`, `with_span_from/4`, `Core.Otel.Messaging.send/5`,
    `process/5` — неизвестный ключ (у `span/3`, `root_span/3`, `with_span_from/4` — и `kind:` вне
    видов span'а, `attributes:` с ключами-атомами) — `ArgumentError`, раньше уходил молча. Порядок
    их аргументов — отдельный пункт ниже.
  - `Core.External.call/4` — без `outcome:` по-прежнему `ArgumentError`, текст — NimbleOptions
    (`required :outcome option not found`).
  - `Core.Outbox.Supervisor.start_link/1`, `watch_list/1` — неизвестный ключ отклонялся и раньше;
    теперь и выключенное дерево (`enabled: false`) отклоняет значение не той формы (раньше оно
    читало только `pollers:`), `nil` у числовой опции по-прежнему проходит как незаданная. Форму
    `connection:` и `writer:` / `via:` поллера (`{модуль, keyword}` / `{модуль, handle}`) и границы
    Prim у `batch_size:`, `lock_duration_seconds:`, `max_attempts:`, `published_ttl_seconds:`
    (`batch_size: 10_000` — больше предела `Core.Outbox.BatchSize`) проверяет схема, тоже при
    `enabled: false`. Правка: убрать из опций выключенного дерева значение не той формы (числовые
    опции — положительное целое в границах Prim или `nil`). Пропуски включённого дерева называются
    одним списком.
  - `Core.Outbox.Test.drain/2`, `settle/2` и старт `Core.Outbox.Test.Reactor` — неизвестный ключ и
    значение не той формы отклонялись и раньше; меняется только текст отказа.
  - Опции старта `Core.Mq.Stream.Reader`, `Core.Mq.Stream.Writer`, `Core.Mq.Kafka.Reader` (схема над
    `start_link/1`): неизвестный ключ раньше проходил молча и давал умолчание, теперь — `ArgumentError`
    из `start_link/1` (`"Core.Mq.Stream.Reader.start_link/1: unknown options […]"`), а не backoff,
    неотличимый от недоступного брокера. `Core.Mq.Client.ensure_available!/1` — так же: неизвестный ключ —
    `ArgumentError`. Значения не той формы отклонялись и раньше, меняется текст.
  - `Core.Es.Projection.Supervisor.start_link/1` (и через неё `child_spec/1`), `watch_list/1`;
    опции старта процесса агрегата `{Agg.Process, opts}` (`use Core.Es.Aggregate.Process`) и
    `Agg.Process.watch_list/1` — неизвестный ключ раньше молча пропускался, теперь `ArgumentError`.
    `Agg.Process.execute/6` — неизвестный ключ и `timeout:` не положительное целое отклонялись и
    раньше, сменился текст (`Core.Es.Aggregate.Process.execute/4: …`).
  - `Core.PubSub.MqSubscriberReliable` (опции старта), `Core.PubSub.MqSubscriberReliable.Supervisor`
    (`start_link/1`, `watch_list/1`, `stream_readers/1`, `kafka_readers/1`), `Core.Web.HealthPlug.init/1`
    — неизвестный ключ отклонялся и раньше. `child_spec/1` подписчика и дерева больше не проверяет
    `name:` (подписчика — и `shutdown:`): неверное имя отклоняет `start_link/1`, неверный
    `shutdown:` — проверка спецификации ребёнка супервизором, а не `ArgumentError` из `child_spec/1`.
  - У функций двух пунктов выше повтор ключа в опциях (`[batch_size: 10, batch_size: 50]`) —
    `ArgumentError` (`unknown options [:batch_size]`); раньше бралось первое значение. Правка:
    собирать опции `Keyword.merge/2`, а не `++`.
  - Отказы проверок деревьев после схемы (`Core.Outbox.Supervisor`, `Core.Es.Projection.Supervisor`,
    `Core.PubSub.MqSubscriberReliable.Supervisor`, процесс агрегата, `Core.Outbox.Test`) называют
    функцию, как и отказ схемы: было `"Outbox.Supervisor: enabled: true — нет обязательных опций …"`,
    стало `"Core.Outbox.Supervisor.start_link/1: enabled: true — нет обязательных опций …"` (у
    `watch_list/1` — её префикс). Правка: `assert_raise` с прежней меткой дерева — на префикс
    функции.

  - Опции старта OTP-процессов `Core.Mq.Dlq.Reader`, `Core.Mq.Dlq.Writer`, `Core.Mq.Stream.Reader`,
    `Core.Mq.Stream.Writer`, `Core.Mq.Kafka.Reader`, `Core.Es.Projection.Reader`,
    `Core.Es.Projection.Listener`, `Core.Outbox.Cleaner`, `Core.Outbox.Poller`,
    `Core.Outbox.Test.Reactor`, `Core.PubSub.MqSubscriberReliable` проверяются в `start_link/1`, до
    порождения процесса: неверные опции — `ArgumentError` из `start_link/1`, а не
    `{:error, {%ArgumentError{}, stack}}` упавшего `init/1`, и отказ называет `start_link/1`
    (`"Core.Outbox.Poller.start_link/1: unknown options […]"`). Под супервизором разницы нет: старт
    дерева падает так же. Отказ `Core.Outbox.Poller` вне дерева очереди остаётся в `init/1`. Правка:
    было `{:error, {%ArgumentError{message: m}, _}} = Mod.start_link(opts)`, стало
    `assert_raise ArgumentError, ~r/Mod\.start_link\/1: /, fn -> Mod.start_link(opts) end`.

  Правка потребителя: убрать из вызова ключ, который не действовал, и передавать значения типа из
  схемы функции; `assert_raise ArgumentError` с текстом `unknown keys` переписать на
  `unknown options`.

- **Опции `Core.Otel.span/3`, `root_span/3`, `with_span_from/4`, `Core.Otel.Messaging.send/5`,
  `process/5` — после колбэка.** Опции стали последним аргументом и необязательными
  (`…, fun, opts \\ []`, `docs/rules/20-agreements.md`, «Context — последний из данных»): схема
  опций проверяет только последний аргумент функции. Типы `Core.Otel.start_opts/0` и
  `Core.Otel.Messaging.opts/0` удалены: тип опций в спеке — `keyword()`, состав — схема опций над
  функцией. Правка потребителя: было
  `Core.Otel.span("charge", [kind: :client], fn -> … end)`, стало
  `Core.Otel.span("charge", fn -> … end, kind: :client)`; пустые опции не передаются:
  `Core.Otel.span("charge", fn -> … end)`; в `bind` хвост после колбэка — маркер `_`:
  `[] <- Core.Otel.span("charge", _, kind: :client)`; `Core.Otel.start_opts()` в спеке →
  `keyword()`.

- **`Core.Helper.StartOpts` сведён к опциям процесса и проверкам дерева; общие custom-типы схемы —
  `Core.Options.Type`.** Опции OTP-процесса проверяет схема над `start_link/1` (`use Core.Options`,
  `@opts_schema`), поэтому функции разбора по ключу удалены: `keys!/3`, `module!/3,4`, `atom!/3`,
  `prim!/4`, `binary!/3,4`, `list!/3`, `term!/3`, `fun!/4,5`, `pos_integer!/3,4`, `boolean!/3,4`,
  `one_of!/5`, `topics_filter!/4`, `name!/3`, `shutdown!/4`, `raise_invalid!/4`. Значения, которые
  проверяет не только запуск процесса, — custom-типы `Core.Options.Type`: `prim/2`, `module/1`,
  `atom/1`, `binary/1`, `term/1` и фрагмент обязательного Prim-ключа `prim_option/2`; фильтр
  топиков — `Core.Outbox.topics_filter/1`; проверка после схемы «значения без повторов» —
  `Core.Options.unique!/4`. В `StartOpts` остаются типы опций процесса `name/1` и `shutdown/1`,
  фрагменты `name_option/0,1` и `shutdown_option/1,2`, `child_spec/3` — спецификация ребёнка с
  умолчанием `shutdown:` из схемы `start_link/1`, — и `process!/3`. Метка `process!/3` и `unique!/4` —
  функция, отклонившая вызов (`"MyApp.Tree.start_link/1"`), как в отказе схемы. Правка потребителя: было `StartOpts.pos_integer!(label, opts, :interval_ms,
  1_000)` в `init/1`, стало `@opts_schema [interval_ms: [type: :pos_integer, default: 1_000,
  doc: "…"]]` над `start_link/1`, вставка `#{Core.Options.docs(@opts_schema)}` в её `@doc` и
  `Keyword.fetch!(opts, :interval_ms)` в `init/1`; доменное значение —
  `{:custom, Core.Options.Type, :prim, [Mod]}` вместо `StartOpts.prim!/4`, свой отказ сложнее
  перечисления — `raise ArgumentError` вместо `raise_invalid!/4`. Норма потребителя `docs/rules/app/17-otp-concurrency.md`, «Опции процессов»,
  переписана так же: опции процесса проверяет схема над `start_link/1`, описание опций — вставка в
  её `@doc`, обязательная опция с умолчанием из `runtime.exs` — `required: true` без `default:`.

- **RabbitMQ Stream: соединение перезапускается, когда исчерпаны номера подписок и producer'ов.**
  Клиент `:rabbitmq_stream` выдаёт номера подписок и producer'ов счётчиком на процесс соединения,
  не переиспользуя и не сбрасывая при переподключении, а в кадр протокола пишет их одним байтом.
  Раньше 256-я за жизнь соединения подписка `Core.Mq.Stream.Reader` уходила брокеру под чужим
  номером и молча не получала данных, а её остановка падала в `unsubscribe`; 256-й producer
  `Core.Mq.Stream.Writer` падал в `publish`. Теперь reader и writer, получив номер больше 255,
  останавливают процесс соединения (`{:shutdown, :ids_exhausted}`, `warning` в лог) и повторяют
  после его рестарта: reader — переподпиской, writer — отказом пачки
  `%Error{code: :connection_ids_exhausted}`, которую outbox повторит. Отказ посреди пачки
  `Core.Mq.Stream.Writer` теперь сначала подтверждает уже отправленное начало пачки: не
  подтвердилось — отказ с индексом 0, и outbox повторит пачку целиком, а не пометит начало
  `published`. Правка потребителя: процесс соединения (`use RabbitMQStream.Connection`) MUST стоять
  под супервизором с `restart: :permanent` — так его заводит `child_spec/1` клиента; было:
  перезапуска не требовалось, стало: без супервизора соединение после остановки не поднимется.

- **ПДн-тесты `use Core.Es.ProjectionCase` больше не проходят молча, если модуль нагрузки ещё не
  загружен.** Тесты «`project/1` принимает уничтоженное ПДн-значение» и «после события уничтожения
  ключа в read-модели нет открытого ПДн» искали поля `subject:` через `function_exported?/3`, а
  она модуль не грузит. Если до теста нагрузку события никто не загрузил (зависит от порядка
  тестов), фикстура выпадала из проверки и тест давал `:ok`. Теперь модуль нагрузки грузится перед
  поиском, и проверяется каждая фикстура с полем `subject:`. Правка потребителя: нет; тест
  проекции, проходивший при таком порядке, может упасть — это дефект проекции, который тест
  пропускал.

- **Фасад больше не подключает кодек субъекта `Core.Es.Personal.Event.Codec`; тип `"core.subject"`
  проверяет сборка кодека событий.** В 0.16.0 `use Core.Codec.Facade` сам дописывал кодек к
  `plugins:`, чтобы поток субъекта писался и читался через фасад, а резерв типа держала проверка
  уникальности типа агрегата фасада. Теперь фасад о событиях не знает: сужение `load/2` и проверки
  сборки отдаёт сам плагин, а `Core.Es.Store` дампит и грузит событие кодеком событий потока,
  передавая ему фасад для вложенных значений. Следствия: `use Core.Es.Event.Codec` с
  `type: "core.subject"` — `CompileError` при сборке кодека, без фасада, текст называет
  зарезервированный тип и кодек библиотеки (было — «тип агрегата "core.subject" объявлен дважды»
  при сборке фасада); `codec.dump(%KeyDestroyed{})` и `codec.load(Core.Es.Personal.Event, _)`
  фасадом потребителя больше не работают. Признак кодека событий — `Core.Es.Event.Codec.codec?/1`;
  `use Core.Codec.Plugin` занимает в модуле имена `__codec_pattern__/1` и `__codec_check__/1`.
  Правка потребителя: нет, если фасад не звали на событии уничтожения ключа; иначе — `Core.Es.Personal.Event.Codec.dump(event, codec)` /
  `Core.Es.Personal.Event.Codec.load(Core.Es.Personal.Event, wire, codec)`.

- **Ошибки опций Prim — `CompileError` с меткой builder'а.** Опции Prim разбираются при раскрытии
  `use` (ADR-0085), а отказ в опции — `CompileError` «<метка>: <ключ>: …» (`docs/rules/20-agreements.md`,
  «Опции `use`»). Поэтому `Core.Prim.validate_kind!/2` стала `validate_kind!/3` с меткой
  builder'а и отказывает `CompileError` вместо `ArgumentError`, а `Core.Prim.DateTime.validate_precision!/1`
  удалена: `precision:` проверяет `use Core.Prim.DateTime`. Правка потребителя: было
  `Core.Prim.validate_kind!(native, kind)`, стало `Core.Prim.validate_kind!(native, kind, label)`;
  ожидание `ArgumentError` на чужой встроенный `kind:` или неизвестный `precision:` → `CompileError`.

- **Ошибки опций профиля `use Core.Codec` — `CompileError` с меткой `Codec:`.** Опции профиля
  разбираются при раскрытии `use` (ADR-0085). Раньше неизвестный формат `uuid:` / `datetime:` /
  `date:` / `decimal:` и неверная `datetime_tz:` отказывали `ArgumentError` «неизвестное значение …» /
  «неизвестная зона datetime_tz: …»; теперь — `CompileError` «Codec: <ключ>: ожидается одно из […],
  получено …» и «Codec: datetime_tz: неизвестная зона …». Правка потребителя: ожидание
  `ArgumentError` на опции профиля → `CompileError`.

- **Ошибка элемента `list:` плагина по полям — ошибка поля с индексом.** Загрузка поля `list:`
  отдавала ошибку элемента (Prim, `cast` enum, вложенной сущности) как есть, и по ней не было видно,
  какое поле и какой элемент её дали. Теперь — как у `set:`: `%Error{ns: :codec, code:
  :invalid_value}` с `module` — типом плагина, `detail: %{field: поле, index: индекс элемента в
  wire}` и причиной в `parent`; у вложенного `list:` — по ошибке на уровень. Не список на месте
  `list:` — та же ошибка, что раньше, плюс `detail: %{field: поле}`. Нагрузка события и поле с
  `subject:` — так же; путь при редакции остаётся. Правка потребителя: было
  `{:error, %Error{module: Name}} = codec.load(T, wire)`, стало
  `{:error, %Error{module: T, detail: %{field: :tags, index: 0}, parent: %Error{module: Name}}}`
  или `Core.Error.root(error)` для причины.

### Новое

- **Структура по полям: `use Core.Struct, fields: [...]`** (ADR-0090; норма —
  `docs/rules/11-domain.md`, «Структура по полям (`Core.Struct`)»). Доменный struct — команда,
  состояние агрегата, вложенная сущность, вариант семейства — объявляется одним списком полей на
  языке спеки полей: `prim:` / `enum:` / `entity:` / `union:` / `list:` / `type:`, `optional: true`
  и `default:`. Из него порождаются `defstruct`, `@enforce_keys` и `@type t` (`prim: Name` →
  `Name.t()`, `optional: true` → `| nil`). Раньше три части писались руками и расходились молча:
  поле в `defstruct`, но не в типе, тип `%__MODULE__{}` без полей. Ручной `defstruct` остаётся
  допустимым и проверяется как раньше; правка потребителя не обязательна.
  - `optional: true` значит только «значение может быть `nil`»; ключ обязателен, пока у поля нет
    `default:`. Необязательное поле без `default:` указывается в каждом `%S{}` явно, и новое такое
    поле роняет сборку каждого литерала, а не даёт тихий `nil`; `optional: true, default: nil` —
    ключ можно не указывать.
  - `default:` — значение поля, выражение (`0`, `:draft`, `[]`, `Currency.new!("RUB")`, атрибут
    `@rub`, объявленный выше `use`). Оно вычисляется один раз при сборке модуля — `now!` /
    `generate` в `default:` дают момент и id сборки, сборка этого не ловит, — и сборка проверяет вид
    результата. `CompileError` `Struct: fields: <поле>: …`: `default:` не того вида, `default: nil`
    без `optional: true`, значение с Prim `personal: true` / `sensitive:` (ушло бы в исходник и
    байткод), `wire:` и `subject:` (без кодека они ничего не значат); полный перечень отказов —
    `@moduledoc` `Core.Struct`.
  - Кодека и конструктора нет: wire задаёт Codec-плагин по полям, сборку — литерал `%S{}`.
  - Команда `use Core.Es.Cmd` принимает структуру по полям как есть: `by` и `at` без `default:` —
    обязательные ключи.
  - Состояние event-sourced агрегата структурой по полям: поле, кроме `id`, без `optional: true` и
    без `default:` — `CompileError` `Es.Aggregate: …`: начальное состояние `struct(Agg, id: id)`
    библиотека собирает мимо обязательных ключей, и до события создания поле без `default:` равно
    `nil`. Поле с `default:` (`[type: :boolean, default: false]`) допустимо — в нём значение по
    умолчанию. Литерал `%Agg{id: id}` собирается, только если у каждого поля, кроме `id`, есть
    `default:` (например `optional: true, default: nil`); иначе в тесте начальное состояние —
    `struct(Agg, id: id)`. Ручной `defstruct` агрегата так не проверяется.
  - Codec-плагин по полям (`fields:` и `variants:`) сверяет со структурой по полям не только ключи,
    но и вид каждого поля, включая вложенный `list:`, и `optional:`: `prim: Name` в структуре и
    `prim: Other` в плагине — `CompileError` `Codec.Plugin: fields: <Тип>: <поле>: вид поля
    расходится со структурой — в структуре [...], в плагине [...]` (у варианта — префикс
    `Codec.Plugin: variants: <Тип>: <поле>`). `wire:` и `default:` (wire-литерал загрузки, не
    значение поля) — только плагина: поле структуры с `optional: true` плагин объявляет тоже
    `optional: true` и без `default:`. У ручного `defstruct` плагин сверяет только ключи.
  - Подписи — `use Core.Labels.Fields` после `use Core.Struct`: вид полей берётся из её спеки, как у
    нагрузки события, и хватает `labels:`; `fields:` рядом — `CompileError` `Labels.Fields: fields:
    спека поля и у структуры по полям …`. Подпись изменения `change:` берёт вид значения из спеки
    `old_value` / `new_value` (разный вид у них — `CompileError`); `value:` рядом —
    `CompileError`.
  - `Core.Helper.Opts.literal!/3` принимает в `expression_keys` элемент `{key, inner_keys}`
    (`[fields: ~w(default)a]`): у записей опции ключи `inner_keys` остаются AST, остальное —
    литерал (`docs/rules/20-agreements.md`, «Опции `use`»).

  Команда, было:

  ```elixir
  use Core.Es.Cmd

  @enforce_keys ~w(name note at by)a
  defstruct @enforce_keys
  @type t :: %__MODULE__{
          name: Name.t(),
          note: Note.t() | nil,
          at: Core.Es.Event.At.t(),
          by: UserID.t()
        }
  ```

  стало:

  ```elixir
  use Core.Es.Cmd

  use Core.Struct,
    fields: [
      name: [prim: Name],
      note: [prim: Note, optional: true],
      at: [prim: Core.Es.Event.At],
      by: [prim: UserID]
    ]
  ```

  Вложенная сущность с подписями, было:

  ```elixir
  defstruct [:city, :checksum]

  use Core.Labels.Fields,
    fields: [city: [prim: City]],
    labels: [city: "Город", checksum: :hidden]
  ```

  стало:

  ```elixir
  use Core.Struct,
    fields: [
      city: [prim: City],
      checksum: [type: :string]
    ]

  use Core.Labels.Fields,
    labels: [city: "Город", checksum: :hidden]
  ```

  У ручного `defstruct [:city, :checksum]` обязательных ключей нет, у структуры по полям оба поля
  без `default:` — обязательные ключи: литерал `%Address{}` без них перестаёт собираться. Плагин по
  полям такой сущности не меняется: он сверяет со структурой ещё и вид полей.

- **Спека полей: поле-множество `set: <спека элемента>` и поле-словарь
  `map: [key: <спека ключа>, value: <спека значения>]`** (ADR-0091). Значения «набор без повторов» и
  «соответствие ключа значению» объявляются видами спеки полей, а не ручным `defstruct` с ручным
  кодеком. Элемент множества и значение словаря — любой вид, как у элемента `list:`, в том числе
  вложенные `set:` / `map:`. Ключ словаря — вид с wire-строкой: Prim со строковой базой
  (`Prim.String`, `Prim.UUID`, `Prim.Compose` над ними, kind встроенный), `enum:` или
  `type: :string`; иное — `CompileError` «map: key: ожидается вид с wire-строкой, получено …», Prim
  `personal: true` или `sensitive:` ключом — `CompileError`: ключ объекта лежит в wire открыто.
  `map:` без `key:` / `value:` или с лишним ключом — `CompileError` с именем поля. `type: :map`
  остаётся: map без спеки ключа и значения.
  - Структура по полям: значение поля `set:` — `MapSet`, в `@type t` — `MapSet.t(<тип элемента>)`;
    значение поля `map:` — map, в `@type t` — `%{optional(<ключ>) => <значение>}` (`| nil` при
    `optional: true`). `default:` — выражение, проверяется по видам: `default: MapSet.new()`,
    `default: MapSet.new([@admin])`, `default: %{}`; список вместо `MapSet`, не map на месте словаря,
    элемент, ключ или значение не того вида — `CompileError` `Struct: fields: <поле>: default: …`.
  - Codec-плагин по полям: wire множества — JSON-список, упорядоченный по JSON-кодировке wire
    элемента (`Jason.encode!/1`): одно значение — один wire, независимо от порядка обхода `MapSet`
    и профиля (`%Date{}` профиля `date: :date` выходит хронологически, как ISO-строки); порядок
    строковый — у целых и `Decimal` `10` раньше `2`. Элементы с равным wire `dump` схлопывает.
    `load` собирает `MapSet`, повторы и порядок в wire не важны. Wire словаря — объект
    `{"<wire ключа>": <wire значения>}` (ключ enum — строка значения), порядок ключей не гарантируется; `load` грузит ключ и
    значение по их видам. Не список / не объект — `{:error, %Error{code: :invalid_value, ns:
    :codec}}` с `detail: %{field: поле}`; невалидный элемент — такая же ошибка с `detail: %{field:
    поле, index: индекс элемента в wire}`, невалидный ключ или значение словаря — с `detail:
    %{field: поле, key: wire-ключ}`, ошибка элемента, ключа или значения — её причина (`parent`).
    Два wire-ключа, которые после загрузки дали один ключ (Prim ключа нормализует значение: UUID с
    дефисами и без), — такая же ошибка с ключом в пути, без `parent`, а не молчаливое схлопывание.
    `default: []` у `set:` и `default: %{}` у `map:` — wire-литерал отсутствующего ключа; другая
    форма (`default: %MapSet{}`) и элемент, ключ или значение непустого литерала не своего вида
    (`set: [type: :string], default: [1]`, ключ enum вне значений) — `CompileError`. Голова
    `dump/2` закрывает поле паттерном `%MapSet{}` / `%{}`.
  - Сверка плагина со структурой по полям учитывает `set:` / `map:` и виды элемента, ключа и
    значения: `set:` против `list:`, `map:` против `type: :map` или другой вид внутри —
    `CompileError` «вид поля расходится со структурой».
  - Нагрузка события (`use Core.Es.Event.Payload`): `set:` и `map:` объявляются, как в команде и
    состоянии агрегата, — тип, `new/N` и wire те же. Персональный Prim элементом `set:` или
    значением `map:` без `subject:` — `CompileError`, как у `list: [prim:]`; с `subject:` поле
    шифруется целиком, множество — уже упорядоченным по JSON-кодировке wire элемента: одно
    значение — один открытый текст. Ошибка загрузки такого поля редактирует причину, а путь
    (`detail: %{field:, index:}` / `%{field:, key:}`) оставляет.
  - Пере-дамп (`Core.Codec.Redump`): формы `{:set, спека}` — элементы переводятся и пишутся в
    каноническом порядке wire (по JSON-кодировке элемента, как у плагина) без повторов, и
    `{:dict, ключ, значение}` — словарь, ключ — `{:prim, Mod}` или `nil`, значение — спека или `nil` (`nil` — часть как есть); `{:map, _}`
    остаётся записью с полями. Плагин по полям выводит обе формы для `set:` / `map:`;
    sensitive-элемент или sensitive-значение снимает поле целиком, как у `list:`.
  - `use Core.View`: поля `set: <спека>` и `map: [key: <спека>, value: <спека>]` — struct держит
    `MapSet` / map с ключами вида (`MapSet.t(<элемент>)`, `%{optional(<ключ>) => <значение>}`),
    наружу — тот же wire, что у плагина: список в том же порядке и объект (ключ enum — строкой).
    jsonb-форму на read-пути (список, строкой — ключ и элемент enum, дата, `Decimal`) `new/1`
    приводит к форме типа: список — в `MapSet`, строку enum — в атом (`cast/1`), значение Prim —
    `Core.Codec.coerce/2`, неприводимое остаётся как есть; литерал `%View{}` в `to_view/1` собирает
    `MapSet` и значения вида сам. Ключ — по правилу спеки полей.
  - Подписи: поле `set:` подписывается строкой, как список; поле `map:` — строкой либо подписями
    ключа и значения `[label:, key:, value:]`, как свободная `type: :map`: у пары две роли, и роль
    значения по виду не угадать. Переход с `type: :map` на `map:` подписи сохраняет: было —
    `limits: [type: :map]` с `limits: [label: "Лимиты", key: "Позиция", value: "Лимит"]`, стало —
    `limits: [map: [key: …, value: …]]` с теми же подписями. Словарь внутри `list:`, `set:` и
    значения `map:` подписей сторон не несёт — `CompileError`. `Core.Labels.Details` отдаёт
    множество видом `:set` — элементы `%{kind, value}` по виду элемента, по возрастанию значения
    (даты хронологически, числа по величине — порядок для человека, он сознательно расходится с
    порядком wire), словарь — видом `:map` со списком пар
    `%{key, value}`, ключ и значение — по своим видам (с подписями ключа и значения —
    `%{label, kind, value}`), пары по возрастанию ключа; вид `:list` не меняется. Полнота подписей
    (`use Core.Labels.Fields`, `Core.Labels.CompletenessCase`) и словарь ссылок (`Core.Labels.Refs`) проходят элемент множества, ключ и значение словаря, как элемент
    `list:`; ручной struct объявляет `set: [text: &f/1]`, как `list: [text: &f/1]`. Map'а внутри
    множества или словаря (`set: [type: :map]`, значение `type: :map`) — `CompileError`, решение у
    неё только `:hidden`, как у `list: [type: :map]`.
  - **Видно клиенту страницы событий.** Событие страницы событий (`Core.Web.Event`,
    `labels: true`) отдаёт поле `set:` видом сведений `"set"` (элементы, как у `"list"`), поле
    `map:` — видом `"map"` (`value` — список пар `{"key": <сведение>, "value": <сведение>}`, у
    сторон `label` — при подписях ключа и значения); в
    OpenAPI-схеме `Detail` — варианты `<Имя>DetailSet` и `<Имя>DetailMap`. Событие без таких полей
    выходит прежним wire. Клиент, разбирающий `kind` закрытым перечислением, добавляет оба вида
    до того, как нагрузка события получит поле `set:` или `map:`.

  Было:

  ```elixir
  defstruct [:roles, :counts]
  @type t :: %__MODULE__{roles: MapSet.t(Role.ID.t()), counts: %{optional(Item.ID.t()) => Qty.t()}}

  # в ручном кодеке — и зеркальный load/3
  def dump(%Access{roles: roles, counts: counts}, codec),
    do: %{
      "roles" => Enum.map(roles, &codec.dump/1),
      "counts" => Map.new(counts, fn {id, qty} -> {codec.dump(id), codec.dump(qty)} end)
    }
  ```

  стало:

  ```elixir
  use Core.Struct,
    fields: [
      roles: [set: [prim: Role.ID]],
      counts: [map: [key: [prim: Item.ID], value: [prim: Qty]]]
    ]

  # в Codec-плагине
  use Core.Codec.Plugin,
    fields: [
      {Access,
       roles: [set: [prim: Role.ID]],
       counts: [map: [key: [prim: Item.ID], value: [prim: Qty]]]}
    ]

  # в нагрузке события — те же поля
  use Core.Es.Event.Payload,
    fields: [
      roles: [set: [prim: Role.ID]],
      counts: [map: [key: [prim: Item.ID], value: [prim: Qty]]]
    ]
  ```

  Wire ручного кодека плагин читает как есть, если форма та же: множество — список в любом
  порядке, словарь — объект с теми же wire ключа и значения. Новый `dump` пишет множество
  упорядоченным по JSON-кодировке элемента — golden-фикстура события с таким полем сверяется
  заново. Ручной кодек словаря
  списком пар — другой wire: переход на `map:` — новый тег события с апкастом.

- **Дашборды подсистем библиотеки поставляет core: `mix core.dashboards.export`** (ADR-0089).
  Дашборд outbox на метриках `Core.Outbox.PromEx` лежит в библиотеке шаблоном
  `priv/dashboards/outbox.json.eex`; задача рендерит его через `PromEx.DashboardRenderer` в каталог
  дашбордов приложения, provisioning файлами остаётся. Раньше каждое приложение держало свою копию
  JSON с префиксом метрик, `title` и `uid` под себя, и переименование метрики в библиотеке молча
  гасило панель. `tags` выгрузки строятся от `otp_app` модуля PromEx, `title` —
  `"<имя приложения> - <подпись дашборда>"`, где имя приложения — ключ `app_title` в
  `dashboard_assigns/0` (по умолчанию `Macro.camelize(otp_app)`: для `:my_app` — «MyApp», а не
  аббревиатура или имя продукта); полный `title` ключом не задаётся, он у каждого дашборда свой.
  `uid` — MD5 от `otp_app` и имени дашборда, без имени модуля PromEx (в отличие от штатных
  дашбордов): переименование модуля не плодит в Grafana второй дашборд. Префикс метрик и единица длительности
  — от `otp_app` и опций плагина в `plugins/0`. Datasource —
  ключ `datasource_id` в `dashboard_assigns/0`, обязателен; пороги стат-панелей — параметры
  шаблона с умолчаниями библиотеки, перекрываются там же (таблица — `Core.PromEx.Dashboards`).
  Набор по умолчанию — по `plugins/0`, флаги — `@moduledoc` задачи. Дашборды `Core.Mq.PromEx`
  входят в набор по опциям плагина: `mq` (RabbitMQ Stream и подписчики) — при `stream_readers:`
  (старый ключ `readers:` плагин не читает, и `mq` по нему не входит), `kafka` (читатели Kafka и
  DLQ в Postgres) — при `kafka_readers:`; DLQ-панели
  `kafka` строятся на `dlq_repo:`, без него пусты. Свежесть выгрузок проверяет
  `Core.PromEx.Dashboards.stale/2`: выгрузки каталога (`<имя>.json` из `names/0`), разошедшиеся
  как JSON с текущим рендером для модуля PromEx; остальные файлы каталога не проверяются.
  `assert_fresh!/2` — вариант для теста: исключение `Core.PromEx.Dashboards.Stale` с файлом и
  командой переэкспорта. Правка потребителя: свои копии дашбордов outbox, MQ и Kafka →
  `mix core.dashboards.export --module MyAppApp.PromEx`, свои пороги и имя приложения в заголовке
  (`app_title`) — в `dashboard_assigns/0`, штатные дашборды с тем же именем — `--assign title=` при
  экспорте (норма — пункт о выгрузках дашбордов ниже); у `Core.Mq.PromEx` с читателями Kafka — `dlq_repo:`;
  панель собственного плагина приложения из копии MQ → доменный дашборд.
  Дашборды `es` (`Core.Es.PromEx`) и `cache` (`Core.Cache.PromEx`) поставляются так же и входят в
  набор по умолчанию по своему плагину; имена проекций, агрегатов и кешей — переменные дашборда
  `projection`, `type` и `cache`, пороги отставания проекции и доли попаданий кеша — в
  `dashboard_assigns/0`. Экспорт без `--dashboard` теперь пишет и `es.json` / `cache.json`, а
  проверка свежести принимает файлы с этими именами за выгрузки. Правка потребителя: свои копии →
  `mix core.dashboards.export --module MyAppApp.PromEx`; свой доменный дашборд с именем `es.json`
  или `cache.json` → переименовать.
  Дашборд `workers` (при `Core.Workers.PromEx`): наблюдаемые процессы, память контейнера
  `Core.Cgroup.PromEx` с порогами-параметрами `workers_container_memory_warning` /
  `workers_container_memory_critical` (умолчания 500 МБ / 1 ГБ) и сбои сбора всех плагинов
  `Core.PromEx.Safe` по регулярке `__name__` (`workers_collect_errors_pattern`, умолчание
  `"<otp_app>_prom_ex_.+_collect_errors_total"`). Дашборд `external` (при `Core.External.PromEx`):
  частота, доля отказов и p95 внешних вызовов, система — переменная `system`, а не литерал
  `system="…"`. Правка потребителя: своя копия дашборда процессов или внешних вызовов →
  выгрузка, свои панели (доменные счётчики, панели одной системы) — доменный дашборд; доработка
  штатного `beam` панелью памяти контейнера → выгрузка `workers`, порог памяти — в
  `dashboard_assigns/0`; свой доменный дашборд с именем `workers.json` или `external.json` →
  переименовать.

- **Проверка формы панелей: `Core.PromEx.Dashboards.form_violations/3` и `assert_form!/3`** (норма —
  `docs/rules/app/21-observability.md`, «Форма панелей»). Панель с растущей меткой (`component`,
  `projection`) рассыпается с каждым процессом и проекцией, а нормы её формы в своде не было:
  приложение держало свою проверку или не держало никакой. Проверка идёт над каталогом дашбордов
  или одним дашбордом и возвращает нарушения — дашборд, заголовок панели, правило, растущие
  метки; `assert_form!/3` для теста падает `Core.PromEx.Dashboards.FormError` с перечнем.
  Охват — запросы на метриках плагинов модуля PromEx: префикс `<otp_app>_prom_ex_` и
  `metric_prefix:` плагинов из `plugins/0`. Закрытый список фиксированных меток задаёт
  библиотека, своя метка приложения — опция `fixed_labels:`; метки экспортёров и выгрузки
  штатных дашбордов PromEx не проверяются. Шаблоны
  библиотеки проходят ту же проверку в её тесте. Правка потребителя: своя проверка формы →
  `Core.PromEx.Dashboards.assert_form!(MyAppApp.PromEx, "deploy/monitoring/grafana/dashboards")` в тесте,
  свои фиксированные метки — в `fixed_labels:`.

- **Механизм ради скорости вводится по замеру benchee, а не по предположению** (норма —
  `docs/rules/app/20-agreements.md`, «Решения о производительности»; `docs/rules/app/13-repos.md`,
  «Снапшоты»; `docs/rules/app/16-caching.md`, «Чек-лист перед включением»). Свод требовал включать
  снапшот, когда свёртка стала заметна в `duration`, но не говорил, как выбрать `every:`, а выгоду
  кеша не проверял вовсе: решение принималось на глаз, и после выкладки сверить его было не с чем.
  Теперь замер идёт в три шага: повод — метрика prod, решение и параметр — сценарий benchee в
  `bench/`, проверка — та же метрика против ожидания, записанного в описание коммита. Для включения
  снапшота и смены `every:` и для включения `.Cached` это MUST, для прочих механизмов ради
  скорости — SHOULD. У кеша ожидание — точка безубыточности по доле попаданий; ниже неё `.Cached`
  SHOULD снимать. Норма действует на новые решения: уже включённые снапшоты и кеши правки не
  требуют. Правка потребителя — при первом таком решении: `{:benchee, "~> 1.5", only: :dev,
  runtime: false}` в `mix.exs` и сценарий в `bench/<тема>_bench.exs`; в `make` и CI сценарий не
  входит.

- **Корень компонента читает конфигурацию сам и не принимает опций** (норма —
  `docs/rules/app/17-otp-concurrency.md`, «Конфигурация корня»; термин «Конфигурация компонента» —
  `CONTEXT.md`). Пример корня в своде объявлял `def start_link(_arg)`: переданные опции молча
  пропадали, а раздел «Опции» в его `@doc` описывал ключ `config/runtime.exs`, а не аргумент.
  Вливать опции поверх конфигурации нельзя: её же без аргументов читают `watch_list/0` и
  `stream_readers/0`, и старт разошёлся бы с наблюдением. Теперь `start_link([])` принимает только
  `[]`, конфигурацию читает одна приватная `config/0` корня с проверкой
  `Core.Options.validate!/3`, а описывает её раздел `## Конфигурация` в `@doc` `start_link/1`.
  Правка потребителя: было `def start_link(_arg)` и `Application.fetch_env!/2` в нескольких
  функциях корня, стало `def start_link([])`, `@spec start_link([])` и одна `defp config` —
  `Application.fetch_env!(:my_app, Key) |> Core.Options.validate!(@config, "config :my_app, Key")`;
  заголовок `## Опции` над схемой конфигурации — `## Конфигурация` со строкой ключа; подмена в
  тестах — `Application.put_env/3`, а не опции в `start_link`.

- **Цепочка команд — `Agg.execute(state, commands)` над списком** (норма — `docs/rules/11-domain.md`,
  «Event-sourced»; ADR-0087). Несколько команд одного event-sourced агрегата одним решением
  приложение сворачивало своей функцией над модулем-переменной (`agg.execute(acc, command)`), и
  состояние чужого агрегата сборка у неё не видела. Теперь генерируемый `execute/2` принимает и
  список: каждая следующая команда решает от состояния после предыдущей, итог — события всех
  команд и состояние после последней; первый отказ — `{:error, _}` этой команды как есть, пустой
  список — `{:ok, {[], state}}`. Процесс агрегата по-прежнему берёт одну команду. Правка
  потребителя: было — своя свёртка `&execute_all(Agg, &1, commands)` в `get_decision`, стало —
  `&Agg.execute(&1, commands)`; своя функция свёртки удаляется.

- **Ключ `wait:` в схеме опций usecase — `Core.Es.Projection.wait_option/0`** (норма —
  `docs/rules/22-projections.md`, «Read-after-write»; `docs/rules/app/10-architecture.md`,
  «Usecases»). Контракт `wait: :none | pos_integer()` задан сводом, а описание ключа каждое
  приложение писало своё, и копии расходились с ним: `:non_neg_integer` пропускал `wait: 0`, а без
  схемы опечатка в ключе молча давала `:none`. Теперь ключ описывает библиотека, своё описание —
  MUST NOT. Правка потребителя со своей схемой: было — `[wait: [type: …, default: :none, doc: …]]`,
  стало — `@opts_schema [wait: Core.Es.Projection.wait_option()]`; `wait: 0` теперь
  `ArgumentError`, вызывающему — `:none`. Usecase без схемы (`Keyword.get(opts, :wait, :none)`)
  переводится на неё по «Схема опций функции» (SHOULD): `use Core.Options`, тот же `@opts_schema`,
  вставка `#{Core.Options.docs(@opts_schema)}` в `@doc` и `Keyword.fetch!(opts, :wait)` в теле.

- **`layout_lint.exs` проверяет блок приватного по его вызывающим** (норма —
  `docs/rules/20-agreements.md`, «Общие приватные»). Правило «приватный, вызываемый более чем из
  одного блока, живёт в `# ===== общее =====`, остальные — в блоке своего вызывающего» держалось
  на ревью. Теперь `make layout-check` (у потребителя — `deps/core/scripts/layout_lint.exs`)
  считает прямые локальные вызовы (`f(x)`, `x |> f()`, `&f/1`, guard и умолчания головы; в `quote`
  — опции и `unquote`) и отказывает, если приватный стоит не в блоке вызывающих. Модуль из одного блока не проверяется.
  Как править: приватный, которого зовут несколько блоков, — в `общее`; приватный из `общее` или
  чужого блока, которого зовёт один блок, — под публичные этого блока.

- **Реактор дублёра outbox требует `queue_target: 5_000` у тестового repo** (норма —
  `docs/rules/app/19-testing.md`, «Доставка outbox»). `Core.Outbox.Test.Reactor` работает на
  соединении sandbox теста и ждёт, пока тест или его HTTP-запрос держит соединение, а sandbox
  отбрасывает ожидающего через `queue_target * 2` — по умолчанию через 100 мс. Под нагрузкой CI
  проход реактора падал `DBConnection.ConnectionError … dropped from queue`, и `settle/2` валил тест
  чужим отказом. Правка потребителя с реактором: в `config/test.exs` у тестового repo добавить
  `queue_target: 5_000`.

- **Страница выборки — в query: `Core.Web.Params.Schema.page/1` и ратчет `Core.Web.ApiSpecCase`**
  (норма — `docs/rules/app/15-web-api.md`, «Поверхности и версии», «Controller»). Свод говорил
  только «выборка — `POST /<resource>/search` с телом», а `Core.Web.Params.page/2` разбирает любую
  map, поэтому `limit` / `offset` уезжали в тело вместе с фильтром, и описание страницы в
  `operation/2` каждое приложение писало своё. Теперь норма: тело несёт фильтр, страница — query у
  любой выборки. `Core.Web.Params.Schema.page/1` (при `open_api_spex`) отдаёт query-параметры
  `limit` / `offset` для `parameters:` с границами `Core.Pagination.Limit` / `Offset` и теми же
  опциями и умолчаниями, что у `Params.page/2`. `use Core.Web.ApiSpecCase, otp_app: :my_app` —
  ратчет на все `ApiSpec` приложения (модули с `@behaviour OpenApiSpex.OpenApi`): провал, если
  схема тела запроса объявляет `limit` / `offset`. Правка потребителя: было — поля `limit` /
  `offset` в схеме тела и `Params.page(OpenApiSpex.body_params(conn), opts)`, стало —
  `parameters: Params.Schema.page(opts)` и `Params.page(params, opts)` из параметров экшена;
  свой модуль описания страницы удаляется; ратчет — `test/my_app_web/api_spec_test.exs`.

- **Схема опций функции: `use Core.Options` и `@opts_schema` над `def`** (норма —
  `docs/rules/20-agreements.md`, «Схема опций функции»; ADR-0086). Опции функции проверялись
  вручную (`Keyword.validate!`, клаузы с `raise ArgumentError`) или не проверялись вовсе, и опечатка
  в ключе молча давала умолчание. Теперь автор объявляет схему NimbleOptions над обычным `def`: вызов
  с ключом вне схемы или значением не того типа — `ArgumentError` `"<Mod.fun/n>: …"` до входа в
  тело, тело получает опции с умолчаниями. Голова функции остаётся авторской, вывод типов видит
  её домен. Опции функции — keyword последним аргументом, который она читает сама: и настройки
  вызова, и поля конструктора `new(opts)` (`Core.Mq.Stream.Credentials.new/1`). Ключ-Prim —
  `{:struct, Mod}` или custom-тип `Core.Options.Type`; сырое значение в Prim схема не переводит:
  её отказ — исключение, а невалидный ввод — `{:error, %Error{}}`. Ошибки объявления —
  `CompileError`: ключ без `doc:`, атрибут над `defp` / `defmacro`,
  висячий атрибут, атрибут между головой без тела и первой клаузой, паттерн или guard кроме
  `is_list/1` на опциях, видимый `@doc` без вставки описания опций, функция со схемой без `@doc` и
  без `@impl` в модуле, у которого `@moduledoc` не `false`. Схема стоит над `@doc`, а описание опций
  автор вставляет в него сам: `#{Core.Options.docs(@opts_schema)}` под заголовком `## Опции`. На
  месте вызова и у потребителя `@doc` со вставкой полный; hover ElixirLS в файле самой функции его
  не вычисляет и показывает пустым. В `@moduledoc` описания опций нет: вычисляемый `@moduledoc`
  ElixirLS в файле модуля не показывает вовсе. Схема стоит у публичной точки входа опций — у
  OTP-процесса над `start_link/1`, у плага над `init/1`; у места использования — только когда точка
  входа сгенерирована в `quote`, объявлена `defdelegate` или отдаёт `opts` функции со своим
  контрактом. Состав опций прозой в `@doc` после перевода функции на схему убирается: он повторил
  бы вставку.
  Данные в форме опций, которые не последний аргумент функции (элементы позиционного списка),
  проверяет `Core.Options.validate!/3` по схеме, собранной `NimbleOptions.new!/1`, с тем же форматом
  отказа. У схемы без обязательных ключей вызов с `[]` NimbleOptions не проходит: умолчания
  проверены при сборке, поэтому custom-тип схемы (`{:custom, mod, fun, args}`) должен быть чистой
  функцией — без env, ETS и процессов. `nimble_options` — прямая зависимость `:core`. Правка
  потребителя не обязательна (SHOULD);
  подключение:

  ```elixir
  use Core.Options

  @opts_schema [limit: [type: :pos_integer, default: 10, doc: "Сколько строк вернуть."]]
  @doc """
  Список строк.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  def list(context, opts \\ []) when is_list(opts), do: ... Keyword.fetch!(opts, :limit) ...
  ```

- **`Core.Helper.Module.exports?/3` — проверка экспорта, которая грузит модуль** (норма —
  `docs/rules/20-agreements.md`, «Экспорт модуля»). `function_exported?/3` отвечает только про
  загруженный код, и ещё не загруженный модуль (ленивая загрузка Mix в dev и test) молча выглядел
  пустым: так `use Core.Es.ProjectionCase` пропускал фикстуры (пункт «ПДн-тесты
  `use Core.Es.ProjectionCase` больше не проходят молча…»). `exports?/3` модуль грузит, а при сборке
  ждёт его компиляции — ответ верен и в макросе, и в рантайме. В библиотеке голый
  `function_exported?/3` запрещён проверкой Credo. Правка потребителя не обязательна; свои проверки
  экспорта рекомендуется перевести: было `function_exported?(mod, :f, 0)`, стало
  `Core.Helper.Module.exports?(mod, :f, 0)`.

- **`Core.Codec.check_readable/1` — годен ли Prim для read-пути.** Правило «Prim, не sensitive,
  значение приводится из wire» было записано и в разборе `prim:` у `use Core.View`, и в
  `Core.Codec.Redump.validate!/1`, и в выводе спеки redump плагина, каждый раз своим каскадом.
  Теперь решает одна функция: `:ok` или `{:error, :not_prim | :sensitive | :not_coercible}`, сама
  не бросает. Sensitive решает раньше приводимости: `Redump.validate!/1` на sensitive-Prim с
  кастомным kind отказывает по sensitive, а не по kind; тип исключения тот же (`ArgumentError`).
  Правка потребителя: нет.

- **Поле `prim:` у `Core.View` принимает `Prim.Compose`; в `Core.Prim` появились `chain/1` и
  `leaf/1`.** Раньше `use Core.View` брал kind самого композита (`:composite`) и падал
  `CompileError` «типизировать нечем», хотя `Core.Codec.coercible?/1` и Redump композит
  разворачивают до leaf-примитива. Теперь kind поля — kind leaf-примитива: композит над приводимой
  базой собирается с типом поля базы, даже со своим `kind:` (правило dump кастомного kind по-прежнему
  объявляет профиль), а композит над базой с кастомным kind — `CompileError`, как сама база.
  `Prim.chain(mod)` отдаёт цепочку `[Mod, Base, …, Leaf]` (`[]` — не Prim), `Prim.leaf(mod)` — её
  leaf (только для Prim). Правка потребителя: было — поле с композитом объявлялось базой
  (`ref: [prim: User.ID]`) или `type:`, стало — можно `ref: [prim: Approver.ID]`; свой спуск по
  `__domain_base__/0` заменяется на `Prim.chain/1` / `Prim.leaf/1`.

- **Вид Prim в сведениях отдаёт `Core.Labels.Kind`; `Core.Labels.Fields` отвечает, подписан ли
  struct и какие поля у него видимы.** Правило «как Prim выходит в сведения» было записано трижды — в
  сведениях, словаре ссылок и ратчете полноты, — и держалось на дисциплине. Теперь `Kind.of(mod)`
  отдаёт данными `{:declared, owner, {:text, fun} | id}` (первое звено цепочки композита с
  `Core.Labels.Text` / `Core.Labels.ID`), `{:plain, :text | :number | :date | :datetime}` или
  `{:unkinded, leaf}` (`kind: :uuid` без объявления), `{:custom, leaf}` (свой kind leaf); `Kind.owned(prim, owner)` — значение владельца
  внутри композита. В `Fields`: `labelled?/1` (грузит или собирает модуль — верно и при сборке, и в
  рантайме), `labels/1` — решение по каждому полю, `visible/1` — видимые поля, у struct'а изменения —
  `old_value` / `new_value` со спекой `change:`. Поведение сведений, словаря ссылок и ратчета не
  меняется. Правка потребителя: было — чтение `__label_fields__/0` / `__label_specs__/0`,
  `Labels.Text.find/1` + `Labels.ID.find/1` со спуском по композиту, стало — `Fields.labels/1` /
  `Fields.visible/1` / `Fields.labelled?/1` и `Kind.of/1`.

- **Подписчик Stream и Kafka в простое не опрашивает reader, а ждёт заявки на готовность.** Раньше
  подписчик звал `get` раз в 100 мс и без сообщений: около 0,06 % ядра на подписчик, у двух сотен
  подписчиков — заметная доля CPU ноды. В `Core.Mq.ReaderReliable` появился необязательный колбэк
  `notify_when_ready/2`: reader один раз шлёт `{:mq_ready, ref}`, когда ему есть что отдать.
  `Core.Mq.Stream.Reader` и `Core.Mq.Kafka.Reader` его объявляют, и
  `Core.PubSub.MqSubscriberReliable` после `:idle` оставляет заявку и следит за reader'ом
  монитором; новое сообщение читается сразу, без ожидания тика. Reader без колбэка (DLQ, свой
  reader потребителя) опрашивается по `poll_interval_ms:`, как раньше; свой reader, объявивший
  колбэк, должен иметь handle-процесс (`GenServer.whereis/1`) — за ним следит монитор; у reader'а с заявкой от
  опции остаётся начальная пауза повтора после ошибки. Код потребителя не меняется. Видно
  снаружи: холостые циклы `[:mq, :subscriber, :cycle]` (`mq_subscriber_cycles_total{result="idle"}`)
  у Stream и Kafka идут по одному на переход в простой, а не каждые 100 мс, — признаком жизни
  подписчика этот счётчик больше не служит.

- **Подписчик DLQ без `poll_interval_ms:` опрашивает таблицу раз в 5 с, а не раз в 100 мс.** Пустой
  `get` у `Core.Mq.Dlq.Reader` — запрос в базу, а записи `requeued` появляются только командой
  оператора: забытая опция стоила 10 холостых запросов в секунду на подписчика. В
  `Core.Mq.ReaderReliable` появился необязательный колбэк `default_poll_interval_ms/0`: reader с
  дорогим пустым опросом объявляет своё умолчание, и `Core.PubSub.MqSubscriberReliable` берёт его,
  когда `poll_interval_ms:` не задан. `Dlq.Reader` отдаёт 5 000; читатели брокеров колбэк не
  объявляют: в простое их не опрашивают вовсе (заявка на готовность), а умолчание 100 мс у них —
  начальная пауза повтора. От интервала опроса считаются и стартовая пауза повтора после
  ошибки, и нижняя граница её потолка (`retry_max_ms:` меньше интервала поднимается до него): у DLQ
  без опции отказы обработчика повторяются через 5, 10, 20, 30 с — до повторного выброса около
  минуты вместо полутора секунд. Явная опция по-прежнему побеждает. Код потребителя не меняется; `poll_interval_ms: 5_000` в дереве
  перечитывания можно убрать.

- **`Core.PubSub.MqSubscriberReliable` отдаёт память после пачки.** Раньше куча подписчика,
  раздутая пачкой сообщений, держала пиковый размер до рестарта процесса: на холостом опросе
  мусора почти нет, и полная сборка не наступала. Теперь первый `:idle` после прочитанных
  сообщений (`:processed` / `:filtered` / `:dlq`) уводит процесс в `:hibernate` — с полной
  сборкой; повторный `:idle` процесс не усыпляет, чтобы не платить полной сборкой за каждый опрос.
  Старт подписки работой не считается, `:error` счёт не меняет. Спящий подписчик виден в
  `current_function` как `:erlang.hibernate/3`, с OTP 29 — `:gen_server.loop_hibernate/4`. Код
  потребителя не меняется.

- **`Core.Web.HealthPlug` берёт репозитории из `:ecto_repos` сам, `repos:` — необязательная**
  (норма — `docs/rules/app/15-web-api.md`, «Проверки живости и готовности»). Раньше `repos:` была
  обязательной, и эндпоинт перечислял репозитории сам: пример нормы `repos: [MyApp.Infra.DAO]` —
  ссылка web на `DAO`, которую тот же ярус запрещает и ловит boundary сборки, а список — копия
  `:ecto_repos`, расходящаяся с ним молча. Теперь без `repos:` readiness проверяет репозитории
  `Core.Config.ecto_repos/0` (новая функция — `:ecto_repos` приложения), прочитанные на каждой
  пробе; `repos:` остаётся подменой.
  Правка потребителя: было — `plug Core.Web.HealthPlug, repos: [MyApp.Infra.DAO]`, стало —
  `plug Core.Web.HealthPlug`.

- **Служебный эндпоинт, Oban Web и Tidewave — нормы яруса потребителя** (норма —
  `docs/rules/app/21-observability.md`, «Служебный эндпоинт», «Сервер метрик», «Oban Web»;
  `docs/rules/app/20-agreements.md`, «Инструменты агента»; термин «Служебный эндпоинт» —
  `CONTEXT.md`). Свод молчал об Oban Web и Tidewave, а сервер метрик описывал без адреса и
  тумблера: приложение подключало их, не опираясь на свод, и случайный `secret_key_base`
  дашборда Oban ломался бы на нескольких нодах. Теперь сервер метрик и отдельный эндпоинт
  дашборда Oban устроены по одному шаблону: свой порт, `ip:` — `{0, 0, 0, 0}` только в prod и
  loopback вне его, порт на хост не публикуется, корень с тумблером и `:ignore`, в test
  выключен. Oban Web без аутентификации — отдельный служебный эндпоинт за прокси с логином,
  с аутентификацией — маршрут в `MyAppWeb.Router` со своим `resolver:` и только чтением по
  умолчанию; `Oban.Met` — ребёнок корня дашборда при `config :oban_met, auto_start: false`;
  `secret_key_base` отдельного эндпоинта — из окружения, один на все ноды. Tidewave MAY:
  `only: :dev`, плаг под `Code.ensure_loaded?(Tidewave)`, только localhost. Правка потребителя:
  литерал `ip:` в корне служебного эндпоинта → ключ `ip:` из `config/runtime.exs`;
  `secret_key_base: :crypto.strong_rand_bytes(…)` → `System.fetch_env!(…)` в
  `config/runtime.exs`; автостарт `oban_met` или `Oban.Met` в `plugins:` →
  `auto_start: false` и ребёнок корня дашборда; `if Mix.env() == :dev do plug Tidewave end` →
  `if Code.ensure_loaded?(Tidewave) do plug Tidewave end`.

- **Дашборды подсистем библиотеки и штатные — выгрузки без ручных правок** (норма —
  `docs/rules/app/21-observability.md`, «Выгрузки дашбордов»; граница ярусов —
  `docs/rules/app/00-index.md`, «Что попадает сюда, а что — в локальный свод»). Свод относил
  дашборды к локальному своду приложения, и выгрузку, отставшую от core или поправленную руками,
  ловила только пустая панель в проде. Теперь выгрузки и нормы обращения с ними — ярус
  потребителя, доменные дашборды и пороги — локальный свод; свежесть выгрузок держит тест
  приложения на `Core.PromEx.Dashboards.assert_fresh!/2`. Правка потребителя: своя копия дашборда
  подсистемы библиотеки → `mix core.dashboards.export --module MyAppApp.PromEx` и тест
  `Core.PromEx.Dashboards.assert_fresh!(MyAppApp.PromEx, "deploy/monitoring/grafana/dashboards")`;
  своя доработка штатного дашборда или выгрузки → отдельная панель доменного дашборда; доменный
  дашборд с именем выгрузки (`outbox.json`) переименовать.
- **Проверки сводов `CredoChecks.UseOptsPerLine` и `CredoChecks.EnumValuesTable` — у потребителя**
  (норма — `docs/rules/app/20-agreements.md`, «Настройки Credo»). Параметры `use` по одному на
  строку и строка таблицы `@moduledoc` у каждого значения `Core.Enum` проверялись только в
  библиотеке. Правка потребителя: в `.credo.exs` — `requires: ["deps/core/scripts/credo_checks.exs"]`
  и в `enabled:` — `{CredoChecks.UseOptsPerLine, []}`,
  `{CredoChecks.EnumValuesTable, [files: %{included: ["lib/", "test/support/"]}]}`.
- **`hackney` — `~> 4.9` вместо `~> 4.0.1`** (override транзитивной зависимости `prom_ex` в
  `mix.exs`). Прежний override держал потребителя на hackney 4.0.x с известными уязвимостями, и
  обойти его можно было только своим override. Правка потребителя: свой
  `{:hackney, "~> 4.0.1", override: true}` → `{:hackney, "~> 4.9", override: true}`, затем
  `mix deps.update hackney`.

### Изменения контракта макросов

- **`events:` у `use Core.Es.Projection` принимает семейство событий.** Семейство
  (`use Core.Es.Event.Family`) раскрывается в модули событий своего кодека и стоит в списке вперемешку
  с модулями и другими семействами. Раньше семейство — `CompileError`, и проекция, которой нужно
  каждое событие агрегата, перечисляла модули: событие, добавленное в агрегат позже, она молча
  пропускала. Теперь его без clause `project/1` сборка замечает предупреждением на строке `use`.
  Событие вместе со своим семейством — `CompileError` «… уже входит в семейство …»; `codec:`
  семейства, не кодек событий этого семейства, — `CompileError`. Проекция с частью событий
  перечисляет модули, как раньше (ADR-0088). Правка потребителя — только у проекции, которой нужно
  всё семейство: было `events: [Account.Event.Opened, Account.Event.Closed, …]`, стало
  `events: [Account.Event]`.

- **Базовый `use Core.Prim` отклоняет неизвестные ключи.** Раньше база проверяла только
  обязательные `cast:` / `name:` / `kind:`, и опечатка во флаге молча снимала редакцию значения:
  `use Core.Prim, …, sensitve: true` собирался с `__domain_sensitive__() == false`, и `inspect/1`
  печатал значение. Теперь неизвестный ключ — `CompileError` «Prim: неизвестные опции: […]», как у
  обёрток (`Prim.String` / … / `Prim.Compose`). Допустимы `cast name kind mutate validate
  custom_mutate custom_validate type_opts pipeline_opts sensitive personal value_type`. Правка
  потребителя: лишний ключ убрать или исправить; было `sensitve: true`, стало `sensitive: true`.

- **`use Core.Web.Event` при `core`, собранном без `open_api_spex`, — `CompileError`, а не схема.**
  Тела OpenAPI-схем события, сведения и видов сведения строит теперь условный модуль библиотеки
  `Core.Web.Event.Schema` (как `Core.Web.Response.Schema`, ADR-0065), а `quote` порождает только
  оболочки модулей и `schema/0`. Модуль есть, только если `open_api_spex` был у приложения при сборке
  `core`. Раньше схема собиралась при раскрытии `use` и от сборки `core` не зависела; теперь
  приложение, добавившее `open_api_spex` после сборки `core`, получает `CompileError` «Web.Event:
  open_api_spex есть, но core собран без него». Форма схемы не изменилась, кроме порядка
  `required` схемы события. Правка потребителя: `mix deps.compile core --force`.

- **`behaviour:` у `use Core.Es.Aggregate.Repo.Pg` — только `use Core.Es.Aggregate.Repo`.**
  Реализация проверяла у `behaviour:` только набор колбэков, а `use Core.Es.Aggregate.Process`
  берёт тип головы `execute` из `behaviour.__es_aggregate_repo__().id`. Теперь
  `use Core.Es.Aggregate.Repo.Pg` требует от `behaviour:` экспорт `__es_aggregate_repo__/0` и берёт
  из него агрегат и Prim идентификатора (пункт «Связи event-sourced агрегата называет один
  владелец…»). Правка потребителя: рукописный behaviour с `@callback` — было
  `behaviour: MyBehaviour`, стало behaviour на `use Core.Es.Aggregate.Repo, aggregate: …`.

- **Связи event-sourced агрегата называет один владелец: новое семейство
  `use Core.Es.Event.Family`, опции-копии уходят** (решение — ADR-0084; норма —
  `docs/rules/11-domain.md`, «Es.Event»). Раньше один и тот же ID агрегата повторялся в каждом
  событии, репозитории и модуле ключа, семейство — в кодеке, `Outbox` и ключах, а сборка держала
  копии сверками задним числом; принадлежность событий кодека семейству не сверял никто, проекция
  находила кодек и агрегат по имени модуля. Теперь семейство владеет `aggregate_id` и `by` и
  называет владельца потока и кодек, кодек — семейством, агрегат — кодеком; остальное билдеры
  берут рефлексией. Старая форма — `CompileError` «нет обязательных опций: …; неизвестные
  опции: …». Правка потребителя:

  | Билдер | Было | Стало |
  |---|---|---|
  | семейство `<Aggregate>.Event` | модуль с `@type t` | `use Core.Es.Event.Family, aggregate:, aggregate_id:, by:, codec:` и `@type t` |
  | `use Core.Es.Event` | `aggregate_id:`, `by:` | `family:` |
  | `use Core.Es.Event.Codec` | `event:` | `family:` |
  | `use Core.Es.Outbox` | `event:` | `family:` |
  | `use Core.Es.Aggregate.Repo` | `aggregate:`, `id:` | `aggregate:` |
  | `use Core.Es.Aggregate.Repo.Pg` | `behaviour:`, `aggregate:`, `id:`, … | `behaviour:`, … |
  | `use Core.Es.KeyReservation` | `event:`, `id:` | `aggregate:` |

  Новые проверки сборки: семейство без `@type t` — `CompileError`; событие из `tags:` не из
  семейства кодека и `codec:` семейства на чужой кодек — `CompileError` в кодеке; семейство кодека
  называет владельцем не агрегат репозитория — `CompileError` в `Repo.Pg` и
  `Repo.Pg.StateStored`; ключ чужого агрегата в `key_reservations:` и `aggregate:` ключа не
  event-sourced агрегат — `CompileError` в `Repo.Pg` и `Es.KeyReservation`;
  `aggregate:` / `codec:` семейства на несуществующий или чужой модуль — предупреждение сборки
  семейства. Неполный `reservation/1` предупреждает на строке `use` ключа, а не репозитория.
  Семейство с одним владельцем потока: общее семейство двух агрегатов с репозиториями разделяется,
  событие входит в один кодек. `Projection.await` не меняется.

- **`use Core.Es.Event` проверяет модуль `payload:` в теле события, несобранный модуль нагрузки —
  `CompileError`.** Поле нагрузки с `subject: :aggregate_id` требует UUID-Prim у `aggregate_id:`
  семейства (ADR-0073). Раньше `use Core.Es.Event` проверял это при раскрытии, а `Payload`, вложенный
  в событие (каноническая раскладка), тогда ещё не собран: проверка молча пропускалась, и событие с
  `subject: :aggregate_id` при не-UUID `aggregate_id:` собиралось. Теперь проверка идёт в теле
  события, а модуль нагрузки, недоступный и там, — `CompileError` «Es.Event: payload: <модуль>
  недоступен». Правка потребителя: событие с `subject: :aggregate_id` при не-UUID `aggregate_id:`
  семейства перестаёт собираться — субъектом поля становится UUID-поле нагрузки или идентификатор
  агрегата переводится на `Prim.UUID`; вложенный `Payload` ниже `use Core.Es.Event` переносится выше:
  было `use Core.Es.Event, …, payload: Payload` и под ним `defmodule Payload`, стало `defmodule Payload`
  над `use`.

- **Опции `use` — только литералом, кроме объявленных выражений** (решение — ADR-0085; норма —
  `docs/rules/20-agreements.md`, «Опции `use`»). Раньше часть builder'ов разбирала опции в теле модуля, и любая
  опция принимала атрибут или вызов функции (`values: @values` у `Enum`, `name: @name` у `Es.Projection`). Теперь
  ключи и опции-литералы проверяются при раскрытии `use`, а выражение принимают только опции, названные в
  `@moduledoc` builder'а. Атрибут или выражение в опции-литерале — `CompileError` «<метка>: <ключ>: ожидается
  литерал, получено …». Список опций выражением целиком — `CompileError` «ожидается литеральный keyword».
  Несобранный модуль в опции-модуле — `CompileError` «<метка>: <ключ>: модуль … недоступен», а не
  `ArgumentError` из `Code.ensure_compiled!/1`.
  `async:` у `use Core.Es.Personal.KeyStoreCase` раньше уходил в `ExUnit.Case` без проверки; теперь — литерал
  boolean, иначе `CompileError` «Es.Personal.KeyStoreCase: async: …». Правка потребителя: атрибут или
  выражение → литерал в вызове; было `values: @values`, стало `values: ~w(a b)a`. Опции, принимающие выражение:

  | Builder | Опции-выражения |
  |---|---|
  | `use Core.Prim` | `name:`, `cast:`, `mutate:`, `validate:`, `custom_mutate:`, `custom_validate:`, `value_type:` |
  | `use Core.Prim.String` и другие обёртки | `name:`, `mutate:`, `validate:` и свои: `re:`, `max_len:`, `namespace:`, `min:` / `max:` у `Prim.Decimal` |
  | `use Core.Enum` | `name:` |
  | `use Core.Codec.Facade` | `plugins:` |
  | `use Core.Codec.Plugin` | `types:`, `variants:` |
  | `use Core.Repo.Pg`, `use Core.Repo.Pg.StateStored` | `query:`, `to_entity:`, `to_model:`, `to_view:`, `to_id:`, `default_filters:` |
  | `use Core.Labels.Text` | `with:` |
  | `use Core.Labels.Fields` | `fields:`, `value:` |
  | `use Core.Web.Event` | `user_ref:` |
  | `use Core.Es.Event.Codec` | `tags:`, `upcasts:` |

  Опции `use Core.Es.Projection` (`name:`, `events:`, `version:`, `personal:`), `use Core.Es.Event.TagsCase`
  (`except_tags:`, `except_types:`) и `fields:` у `use Core.Es.Event.Payload` — только литералы.

## 0.16.0

### Ломающие изменения контракта

- **Подписчики компонента — одна функция для дерева и теста, очередь outbox в `:test` выключена**
  (норма — `docs/rules/app/19-testing.md`, «Доставка outbox»). Раньше свод не говорил, откуда тест
  берёт подписчиков, и копия списка в тесте расходилась с деревом молча; включённый в тестах
  поллер резервировал бы записи, которые должен доставить дублёр `Core.Outbox.Test`. Теперь список
  подписчиков компонента MUST отдавать одна функция приложения — её зовут и `topics:` дерева
  `Core.PubSub.MqSubscriberReliable.Supervisor`, и тест, — а дерево `Core.Outbox.Supervisor` в
  `:test` MUST быть выключено. Правка потребителя:
  - было: список подписчиков собран прямо в `topics:` корня компонента, очередь в тестах включена
    по env;
  - стало: `MyApp.Notify.subscribers/0` для дерева и теста, тумблер очереди в `:test` даёт
    `enabled: false`.

- **Новая тема свода — `23-personal-data.md`, в обоих ярусах** (норма — `docs/rules/00-index.md`,
  «Карта свода»; `docs/rules/app/00-index.md`, «Нумерация»). Свод персональных данных приезжает к
  потребителю файлами `deps/core/docs/rules/23-personal-data.md` и
  `deps/core/docs/rules/app/23-personal-data.md`; локального файла этой темы у приложения нет,
  поэтому `deps/core/scripts/rules_lint.exs --consumer` требует её доставку и без неё падает.
  Правка потребителя:
  - строка таблицы карты свода в `AGENTS.md` с путём `deps/core/docs/rules/23-personal-data.md` и
    скиллом `personal-data`;
  - скилл `.claude/skills/personal-data/SKILL.md` с содержательным `description:` и ссылками на
    оба файла — `deps/core/docs/rules/23-personal-data.md` и
    `deps/core/docs/rules/app/23-personal-data.md`.

- **ПДн помечаются `personal: true`, поле нагрузки события с ними — `subject:`** (норма —
  `docs/rules/12-errors.md`, «Prim: `personal: true`»; `docs/rules/23-personal-data.md`,
  «Разметка»). Раньше свод требовал помечать ПДн `sensitive: true`, и в `es_events` и outbox они
  лежали открытыми навсегда. Теперь ПДн — `personal: true` (MUST): шифрование под ключом субъекта
  и его уничтожение действуют по разметке поля нагрузки, а `sensitive:` закрыл бы значению
  read-путь. Перемаркировка тянет `subject:` на поля нагрузки событий с этим Prim — тег прежний,
  записанные открытыми строки читаются как раньше, — миграцию хранилища ключей и KEK. Правка
  потребителя:
  - было: `use Core.Prim.String, name: "ФИО", sensitive: true`, поле `holder: [prim: Holder]`;
  - стало: `personal: true`, поле `holder: [prim: Holder, subject: :aggregate_id]`, делегирующая
    миграция `Core.Es.Personal.KeyStore.Migration` и конфигурация `Core.Es.Personal.KeyStore.Pg`.

- **`Core.Codec.load_composite/3` редактирует `detail` по флагу композита.** Раньше ошибку базы
  load композита отдавал как есть, и `sensitive`-композит над обычной базой выдавал сырое
  значение в `detail` — в логи и службу учёта ошибок через `inspect/1`. Теперь у композита с
  `sensitive: true` или `personal: true` `detail` всей cause-цепочки ошибки базы —
  `{:redacted, n}` / `:redacted`; у обычного композита ошибка прежняя. Правка нужна только коду,
  который читал сырое значение из `detail` такой ошибки:
  - было: `{:error, %Error{detail: raw}} = InCodec.load(Agg.SecretRef, raw)`;
  - стало: `{:error, %Error{detail: {:redacted, _}}}`; значение — у вызывающего, в `raw`.

- **Колонки операции, сеанса и основания в `es_events`; записанное событие несёт операцию**
  (решение — `docs/adr/0081-operation-envelope.md`; норма — `docs/rules/13-repos.md`, «Хранилище
  событий», `docs/rules/app/18-migrations.md`, «Таблицы библиотеки»). Раньше `Core.Es.Store` писал
  только `by` и `at`. Теперь запись идёт и в колонки `operation_id`, `session_id`, `basis_id`, а у
  выкаченной базы их нет: без миграции запись событий падает на несуществующей колонке. Каждое
  записанное событие получает операцию, поэтому прочитанное событие больше не равно построенному.
  Правка потребителя:
  - было: только делегирующая миграция `CreateEsEvents`; стало: ещё миграция со своим timestamp
    `def up, do: Core.Es.Migration.add_operation_columns()`, `def down, do: :ok`;
  - было: `assert built == written` в тесте записанного события; стало:
    `assert %{built | operation_id: written.operation_id} == written`.

### Новое

- **Проверки живости и готовности — `Core.Web.HealthPlug`** (норма —
  `docs/rules/10-architecture.md`, «Граница HTTP»; `docs/rules/app/15-web-api.md`, «Проверки
  живости и готовности»). Раньше `/health` приложение писало само, и проверка базы без таймаута
  либо отсутствовала, либо висла вместе с пулом. Теперь плаг отвечает на `health_path:`
  (`/health`) `200` `ok` без проверок, а на `ready_path:` (`/ready`) — `SELECT 1` по каждому из
  `repos:` с пределом `timeout:` (1000 мс): `200` `ok` либо `503` `unavailable` и `warning` в лог;
  после ответа `halt`, прочие пути проходят дальше. Неверные опции — `ArgumentError` на `init/1`.
  Правка потребителя:
  - было: `get "/health", HealthController, :show` в роутере;
  - стало: `plug Core.Web.HealthPlug, repos: [MyApp.Infra.DAO]` в `MyAppWeb.Endpoint` до
    `Plug.Telemetry`; liveness-проба — `/health`, healthcheck compose и балансировщик — `/ready`.

- **Дублёр доставки outbox `Core.Outbox.Test`: `drain/2`, реактор и `settle/2`** (решение —
  `docs/adr/0082-outbox-delivery-test-double.md`; норма — `docs/rules/19-testing.md`, «Доставка
  outbox»). Раньше цепочку «команда → outbox → подписчик другого контекста» тест приложения без
  брокера проверить не мог: подписчик читает только брокер, а `Core.MqFake.*` к потребителю не
  приезжают. Теперь `drain(subscribers)` в процессе теста и в его sandbox резервирует записи outbox
  тем же `Core.Outbox.Repo`, отмечает их `:published`, переводит в сообщение той же функцией, что
  доставка в брокер, и ведёт подписчиков по журналам топиков тем же шагом обработки, что
  `Core.PubSub.MqSubscriberReliable`: `filter`, `{:skip, _}`, `{:reject, _}` и исключения ведут себя
  одинаково. Подписчики — тот же keyword, что получает подписчик дерева: `name` — имя курсора,
  `subscribe_data` — данные `on_message`, сетевые ключи игнорируются. Вызов — один проход: записи,
  сделанные обработчиками, уходят следующим. Ошибка с повтором держит подписчика на сообщении до
  следующего вызова, исчерпание `max_attempts` и отказ без повторов кладут сообщение в мёртвые
  письма — `Core.Outbox.Test.dead_letters/1`.

  Тесту через HTTP, где запрос ждёт проекцию события реакции, — реактор
  `Core.Outbox.Test.Reactor`: поднятый `start_supervised`, он зовёт `drain/2` раз в 10 мс в sandbox
  теста, ставя себе `$callers = [владелец]`. `settle(reactor)` ждёт пустого outbox, курсоров в
  конце журналов и отсутствия застрявших; по пределу (5 с, `timeout:`) валит тест
  `Core.Outbox.Test.NotSettled` со списком: топик, тег, `event_id`, подписчик, попытки, последняя
  ошибка. Мёртвое письмо валит `settle/2`, если не передано `dead_letters: :allow`;
  `dead_letters/1` принимает и реактор. Правка потребителя:
  - было: сквозной тест цепочки реакций только под тегом брокера;
  - стало: `:ok = Core.Outbox.Test.drain(MyApp.Notify.subscribers())` после записи — по вызову на
    звено цепочки; в приёмочном тесте через HTTP —
    `start_supervised!({Core.Outbox.Test.Reactor, subscribers: MyApp.Notify.subscribers()})` и
    `:ok = Core.Outbox.Test.settle(reactor)` перед проверками.

- **Задачи релиза `Core.Release.migrate/1`, `Core.Release.rollback/3`,
  `Core.Outbox.Release.requeue/1` и `Core.Outbox.Release.republish_since/2`** (норма —
  `docs/rules/app/10-architecture.md`, «Задачи релиза»; `docs/rules/app/14-events-outbox.md`,
  «Runbook: восстановление базы»). Раньше миграции на релизе приложение прогоняло своим обходом
  `Ecto.Migrator`, `:failed` записи outbox возвращались в очередь только `mix outbox.requeue`,
  которого в релизе нет, а после восстановления базы события окна в пересозданные топики вернуть
  было нечем. Теперь `migrate(:my_app)` накатывает невыполненные миграции каждого репозитория из
  `:ecto_repos`, `rollback(:my_app, repo, version)` откатывает репозиторий до `version` включительно,
  `Core.Outbox.Release.requeue(:all | ids)` зовёт `requeue_failed/2` репозитория outbox, а
  `republish_since(:my_app, since)` одной транзакцией пишет в outbox записи `:new` из строк
  `es_events` с `at` не раньше `since`: топики находит по outbox-модулям приложения, запись собирает
  как путь записи, без `traceparent`. Задачи поднимают только репозиторий и печатают оператору число
  миграций или записей, у переопубликации — по каждому найденному топику. Правка потребителя:
  - было: `Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))` по
    `:ecto_repos` в `MyAppApp.Release`;
  - стало: `def migrate, do: Core.Release.migrate(:my_app)`, возврат outbox —
    `Application.load(:my_app)` и `Core.Outbox.Release.requeue(target)`, переопубликация —
    `def outbox_republish_since(since), do: Core.Outbox.Release.republish_since(:my_app, since)`.

- **Операция, сеанс инициатора и основание в конверте события** (решение —
  `docs/adr/0081-operation-envelope.md`; норма — `docs/rules/14-events-outbox.md`, «Операция, сеанс
  инициатора и основание», `docs/rules/13-repos.md`, «Хранилище событий»). Раньше конверт нёс
  только `by` и `at`, и события одной транзакции нельзя было собрать в одно изменение. Теперь
  события любого пути записи (event-sourced, state-stored с событиями, уничтожение ключа субъекта)
  несут `operation_id`, `session_id`, `basis_id` — в `es_events`, на странице потока, в пачке
  проекции, в конверте записи outbox, а операция — ещё и заголовком `operation_id`. Значения
  берутся из `%Context{}` аксессорами `Core.Context.Operation`, `Core.Context.Session`,
  `Core.Context.Basis`; без операции в контексте библиотека создаёт UUID v7 на внешнюю транзакцию
  (повтор `Core.Es.Transact` — новая операция). Основание подписчик получает сам: шаг обработки
  `MqSubscriberReliable` кладёт заголовок `operation_id` сообщения в контекст `on_message` как
  `Core.Context.Basis`, и события реакции несут `basis_id`; сообщение без заголовка (внешний
  источник, старая запись outbox) обрабатывается без основания, кода подписчика это не меняет.
  Пустые ключи в wire не пишутся: у события без операции конверт прежний, старый конверт читается
  с `nil`. Колонки `es_events` и сравнение событий в тестах — «Ломающие изменения контракта».
  Сеанс — по желанию:
  - было: событие запроса без сеанса;
  - стало: web-плаг кладёт сеанс функцией фабрики `with_session/2` через
    `Core.Context.Session.put/2` (`docs/rules/app/11-domain.md`, «Context»).

- **Страница выборки с фильтром — `Repo.Pg.page_by/6`** (норма — `docs/rules/13-repos.md`, «Read
  (`<Aggregate>.ReadRepo`)»). Раньше `Repo.Pg.list_by/4` фильтровал без страниц, а `Repo.Pg.page/5`
  пагинировал без фильтра, и поиск страницами требовал своего запроса и своего `count` с копией
  фильтра. Теперь `Repo.Pg.page_by(@pg, filter, limit, offset, context, opts \\ [])` берёт тот же
  `dynamic`, что `list_by`, и отдаёт `Pagination.Result` с `total` по этому фильтру; опции — как у
  `page`. Правка нужна только ReadRepo со своей страницей по фильтру:
  - было: `from(x in ..., where: ^filter, limit: ..., offset: ...)` и отдельный `count`;
  - стало: `Repo.Pg.page_by(@pg, Specs.by_title(title), limit, offset, context)`.

- **Доменное время — `Core.Clock` и тестовые часы `Core.Clock.Test`** (решение —
  `docs/adr/0083-domain-time-seam.md`; норма — `docs/rules/11-domain.md`, «Доменное время
  (`Core.Clock`)», `docs/rules/19-testing.md`, «Время», `docs/rules/app/19-testing.md`, «Доменное
  время»). Раньше `now/0` у Prim даты и времени звал системные часы, и историю с истечением срока
  через usecase или HTTP тест мог проверить только ожиданием. Теперь `now/0` / `now!/0` у
  `use Core.Prim.DateTime`, `today/0` / `today!/0` у `use Core.Prim.Date` и новый `Core.Clock.now/0`
  берут время у реализации из `config :core, clock:` (читается на каждый вызов, по умолчанию
  `Core.Clock.System`). `Core.Clock.Test` на новой обязательной зависимости `nimble_ownership`
  останавливает (`freeze/1`) и сдвигает (`advance/1`) время процесса теста; его видят процессы с
  тестом в `$callers`, процессы после `allow/2` и, в глобальном режиме `global/0`, все процессы VM;
  из глобального режима тест возвращается `on_exit(&Core.Clock.Test.private/0)`.
  Время записей outbox, поллер, аренды, уборка, хранилище ключей субъектов, читатель проекции и
  метрики идут по реальному времени; время события уничтожения ключа субъекта — доменное. Правка
  потребителя — только тестовая обвязка:
  - было: `config/test.exs` и `test/test_helper.exs` без часов;
  - стало: `config :core, clock: Core.Clock.Test` и `:ok = Core.Clock.Test.start()` до
    `ExUnit.start/1`.

- **Ожидание проекции до события заданной версии — `await/4` модуля проекции** (решение —
  `docs/adr/0080-await-event-of-version.md`; норма — `docs/rules/22-projections.md`,
  «Read-after-write»). Раньше `await/3` брал цель на момент вызова: событие, которое после commit
  запишет реакция другого контекста, ещё не записано, и ожидание отдавало `:ok` по своей записи —
  итог реакции чтение не видело. Теперь `use Core.Es.Projection` генерирует ещё и
  `await(Agg, %Agg.ID{} = id, %Core.Version{} = version, timeout)`: цель — событие этой версии,
  даже если поток ушёл дальше; пока его нет, цель перечитывается на каждом сигнале и шаге. Исходы
  прежние — `:projection_timeout`, если событие не появилось за `timeout`, `:projection_rebuilding`
  в пересборке; в `await: :inline` без события после `:idle` — сразу `:projection_timeout`. Span
  `await <имя>` у `await/4` несёт `core.es.aggregate.version`. `await/3` не меняется; правка нужна
  только usecase, который отвечает итогом реакции:
  - было: свой цикл опроса read-модели или сразу `{:accepted, id, version}`;
  - стало: `Order.Projection.await(Order, id, Version.next(version), timeout)` по `wait:`.

- **ПДн в событиях: шифрование под ключом субъекта и уничтожение ключа** (решения —
  `docs/adr/0072-key-per-data-subject.md` … `docs/adr/0079-key-destruction-event-for-projections.md`;
  норма — `docs/rules/23-personal-data.md`, `docs/rules/app/23-personal-data.md`). Первая часть —
  разметка ПДн у Prim. Раньше ПДн можно было скрыть в выводе только `sensitive: true`, а он
  закрывает значению read-путь: `Core.View` даёт `CompileError`, Redump вырезает поле, и ПДн не
  показать клиенту. Теперь `personal: true` скрывает значение, как `sensitive:` — `inspect/1` без
  значения, `detail` отказа `new` и всей cause-цепочки `{:redacted, n}` / `:redacted`, — но
  `Core.View` и Redump его пропускают. Флаги независимы, оба вместе допустимы (тогда read-путь
  закрыт). Новая функция — `__domain_personal__/0` у каждого Prim. Извлечённое значение (`Prim.value/1`, строка в `raise`) библиотека
  не скрывает: норма приложения — `deps/core/docs/rules/app/23-personal-data.md`, «Вывод».
  Правка нужна только Prim с ПДн, которые показываются клиенту:
  - было: `use Core.Prim.String, name: …, max_len: 32` — без флага, значение печатается в логах;
  - стало: `use Core.Prim.String, name: …, max_len: 32, personal: true`.

  Вторая часть — разметка ПДн-поля нагрузки события и уничтоженное ПДн-значение в кодеке
  (`docs/rules/23-personal-data.md`, «Поле нагрузки события (`subject:`)» и «Уничтоженное
  ПДн-значение»). Поле нагрузки `Core.Es.Event.Payload` объявляет `subject:` — `:aggregate_id`
  или UUID-поле той же нагрузки, под чьим ключом лежит значение. Кодек событий на `dump` кладёт на
  место значения такого поля маркер `%Core.Es.Personal.Marker{}` (идентификатор субъекта и
  wire-значение), который JSON не кодирует: шифрует его писатель wire-формы (пятая часть). На
  `load` `{"$pd": null}` в поле с `subject:` даёт `%Core.Es.Personal.Destroyed{}` на месте поля, в
  поле без `subject:` — `:invalid_value`, а `{"$pd": "<строка>"}` — `:sealed_personal_value`
  (`ns: :codec`). В `@type t` нагрузки поле с `subject:` получает `| Destroyed.t()`, `new/N` его
  не принимает, `Inspect` нагрузки поле не выводит, `detail` ошибки `load` под ним
  отредактирован. Кодек событий отдаёт поля с `subject:` по событиям — `__es_subjects__/0`.
  Правка нужна только событиям с ПДн:
  - было: `fields: [phone: [prim: Order.Phone]]`;
  - стало: `fields: [recipient_id: [prim: Order.RecipientID], phone: [prim: Order.Phone,
    subject: :recipient_id]]`.

  Третья часть — хранилище ключей субъектов (`docs/rules/23-personal-data.md`, «Хранилище
  ключей»; ADR-0075). Порт `Core.Es.Personal.KeyStore` шифрует, расшифровывает, считает индекс и
  уничтожает ключ субъекта пачками; ключ его не покидает. Встроенная реализация по умолчанию —
  `Core.Es.Personal.KeyStore.Pg`: таблица `es_subject_keys` в базе событий, ключ субъекта под KEK
  из конфигурации, AES-256-GCM из `:crypto`, без кеша. Реализацию резолвит
  `Core.Config.key_store/0`, `Core.Config.validate!/0` проверяет её колбэки. Контрактный набор своей
  реализации — `use Core.Es.Personal.KeyStoreCase, impl: …`.
  Правка нужна только приложению с ПДн в событиях:
  - миграция — было: таблицы нет; стало: делегирующая миграция
    `defdelegate up, to: Core.Es.Personal.KeyStore.Migration` (и `down`);
  - конфигурация — было: нет; стало: `config :core, Core.Es.Personal.KeyStore.Pg, keks: %{1 =>
    "<base64 32 байт>"}, current_kek: 1, index_secret: "<base64 32 байт>"` — набор версий KEK с
    явной текущей и секрет индекса отдельно от KEK; литералы теста — в `config/test.exs`;
  - старт — `Core.Es.Personal.KeyStore.Pg.ensure_configured!()` в `start/2`;
  - своя реализация порта (СКЗИ, Vault, KMS) — `config :core, Core.Es.Personal.KeyStore, MyImpl`.

  Четвёртая часть — уничтожение ключа субъекта (`docs/rules/23-personal-data.md`, «Уничтожение
  ключа субъекта»; `docs/rules/app/23-personal-data.md`, «Usecase уничтожения»; ADR-0076,
  ADR-0079). Раньше операции уничтожения ключа субъекта не было: порт закрыт внутренним фасадом
  `Core.Es.Personal.Port`, а сигнала read-моделям нет. Теперь
  `Core.Es.Personal.destroy_key(subject_id, by, context)` → `Result.unit()`:
  `subject_id` и `by` — UUID-Prim, транзакция вызывающего, если открыта, иначе своя; ключ уничтожен
  в момент commit, повтор — `:ok`, субъект без ключа получает след, сбой хранилища —
  `{:error, %Error{kind: :app}}`. В той же транзакции операция пишет в `es_events` событие
  уничтожения ключа `Core.Es.Personal.Event.KeyDestroyed` (кодек `Core.Es.Personal.Event.Codec`,
  Prim `Core.Es.Personal.SubjectID` и `Core.Es.Personal.ActorID`), если его нет в потоке субъекта.
  Контракт хранения: тип агрегата `"core.subject"` зарезервирован, поток субъекта — тег
  `"core.subject.key_destroyed"`, версия `1`, нагрузки нет; строки остаются в `es_events` навсегда,
  в outbox событие не идёт. Правка нужна только приложению с ПДн — usecase уничтожения:
  - было: ключ не уничтожался;
  - стало: `Transact.run(DAO, fn -> with :ok <- Core.Es.Personal.destroy_key(id, by, context),
    do: write_act(id, by, context) end)` с `by` из `CurrentUser.get(context)` до транзакции.

  Пятая часть — ПДн-значение в `es_events` и outbox (`docs/rules/23-personal-data.md`, «Форма в
  хранении и доставке»; ADR-0073, ADR-0074). Раньше событие с полем `subject:` не записывалось:
  маркер падал в `Jason.Encoder`. Теперь `append` репозитория обоих видов шифрует значение под
  ключом субъекта в той же транзакции: `Core.Es.Store.append` — маркеры пачки одним вызовом `seal`,
  flush — записи outbox отдельным проходом перед `outbox_repo().append`; в строке и теле сообщения —
  `{"$pd": "<base64>"}`, ключ субъекта создаётся транзакцией записи. Запись ПДн уничтоженного
  субъекта — `{:error, %Error{ns: :key_store, code: :subject_destroyed}}` с откатом; его и сбой
  хранилища `Es.Transact` не повторяет; `%Destroyed{}` в новом событии — `ArgumentError`. Все пути
  чтения — свёртка и хвост со снапшотом, `page_stream`, пачка проекции,
  `Core.Es.Store.Test.events!/2` — расшифровывают `$pd` пачкой до апкаста: после `destroy_key/3` то
  же событие читается с `%Destroyed{}`. Исходы чтения: сбой хранилища ключей — `{:error, _}` у
  `get` / `get_decision` / `get_many` / `refresh` и страницы, повтор у проекции; нечитаемое
  значение — `:unreadable_personal_value` (`ns: :es`), как нечитаемое событие; исключение апкаста
  или `load` на строке с расшифрованным `$pd` — ошибка `:upcast_raised` (`ns: :es`, `:app`) с
  `event_id` и модулем исключения, без текста и аргументов кадров. Правки нет: событие с полем
  `subject:` раньше не записывалось, а строки без `$pd` читаются и падают как раньше.

  Снапшот агрегата с ПДн в событиях (`docs/rules/13-repos.md`, «Снапшоты»;
  `docs/rules/23-personal-data.md`, «Форма в хранении и доставке»; ADR-0076). Раньше снапшот
  хранил состояние `term_to_binary` открытым, и ПДн агрегата-лица пережили бы уничтожение ключа в
  `es_snapshots`. Теперь снапшот агрегата, у всех ПДн-полей которого `subject: :aggregate_id`,
  шифруется всегда: состояние целиком — одно ПДн-значение субъекта `aggregate_id`, AAD — тип
  агрегата, id, версия и маркер; признак шифрованного снапшота входит в маркер. Схема
  `es_snapshots` и опции `snapshot:` прежние, маркер агрегата без ПДн не меняется. Чтение
  расшифровывает снапшот тем же вызовом `open`, что и ПДн-значения хвоста: ключ уничтожен — отказ
  снапшота на `debug` и полная свёртка с `%Destroyed{}`, шифротекст не открылся — `warning` и
  полная свёртка, сбой хранилища — `{:error, _}` у `get` / `get_decision` / `get_many` /
  `refresh`. Запись после commit шифрует снапшоты одним `seal`; `:subject_destroyed` — снапшот не
  пишется, лог `debug`; чтение, видевшее уничтоженный снапшот или значение, запись не пытается.
  После уничтожения ключа поток сворачивается целиком. Правка нужна только агрегату-лицу со
  снапшотами, записанными до разметки `subject:`: строку прочитанного потока перезапишет
  шифрованный снапшот (маркер другой), непрочитанного — останется открытой:
  - было: открытые строки `es_snapshots` типа агрегата;
  - стало: `DELETE FROM es_snapshots WHERE aggregate_type = '<тип>'` миграцией вместе с разметкой.

  ПДн-значение на странице событий (`docs/rules/23-personal-data.md`, «Уничтоженное ПДн-значение»;
  `docs/rules/app/15-web-api.md`, «Событие страницы событий»; ADR-0074). Раньше `to_wire/2` модуля
  с `use Core.Web.Event` отдавал в `payload` маркер ПДн-значения, и ответ не кодировался в JSON, а
  сведения события (`labels: true`) падали на `%Destroyed{}`. Теперь `to_wire/2` снимает маркеры
  сам: живое ПДн-значение уходит открытым wire-значением — права на него проверяет usecase страницы
  событий, — уничтоженное — `{"$destroyed": true}` на месте поля целиком, любого вида. Это контракт
  клиента страницы событий: ключ `$destroyed` camelize не меняет и с wire-ключом поля не совпадает;
  описание схемы `payload` называет форму. В сведениях поле с уничтоженным значением — новый вид
  сведения `destroyed` с подписью и без `value` (`{"label": …, "kind": "destroyed"}`; у элемента
  списка и стороны изменения — `{"kind": "destroyed"}`): `kind` задаёт форму `value`, и схемы
  прежних видов не меняются, а в `oneOf` схемы `Detail` — новый вариант `<Имя>DetailDestroyed`.
  `Core.Labels.Details.build/1` отдаёт такое поле как `%{label, kind: :destroyed}`. Свой
  `Jason.encode(OutCodec.dump(event))` мимо `Core.Web.Event` на маркере отказывает без значения в
  тексте. Правка нужна только клиенту страницы событий с ПДн-полями:
  - `payload` — было: ПДн-поле события не отдавалось, ответ падал на маркере; стало: значение поля —
    его wire-значение или `{"$destroyed": true}`, клиент разбирает оба;
  - сведения — было: видов девять, у каждого `value`; стало: ещё вид `destroyed` без `value`, клиент
    рисует его по `kind`, а не по форме значения.

  Тестовая поддержка без БД и хранилища ключей — `Core.Es.Personal.Test` (норма —
  `docs/rules/19-testing.md`, «Event-sourced агрегат»; `docs/rules/14-events-outbox.md`,
  «Golden-фикстуры»). Раньше событие с уничтоженным значением в тесте было не собрать: `new/N`
  нагрузки отвергает `%Destroyed{}`, а тело golden-фикстуры не получить из дампа — маркер
  ПДн-значения JSON не кодирует. Теперь `destroyed(payload | event, fields \\ :all)` ставит
  `%Destroyed{}` в поля с `subject:` (поле без него — `ArgumentError`), а `fixtures(event)` отдаёт
  тела фикстур `%{open: map(), destroyed: map() | nil}` — открытой и уничтоженного варианта, дамп
  через фасад. Правка нужна только агрегатам с ПДн-полями — тест `evolve` через `fold/2` на
  уничтоженном значении:
  - было: теста нет, `evolve` над `Holder.value(payload.holder)` падает после уничтожения ключа;
  - стало: `Account.fold(state, [Core.Es.Personal.Test.destroyed(event)])` и `evolve`, принимающий
    `%Destroyed{}`.

  Процесс агрегата с ПДн в событиях (`docs/rules/13-repos.md`, «Процесс агрегата»;
  `docs/rules/23-personal-data.md`, «Состояние в памяти»; `docs/rules/app/17-otp-concurrency.md`,
  «Проекции и процессы агрегата»; ADR-0076). Раньше процесс на id держал состояние агрегата
  бессрочно, пока идут команды, и ПДн субъекта жили бы в памяти ноды после уничтожения его ключа;
  отчёт о падении процесса печатал состояние и запрос команды. Теперь у `{Agg.Process, opts}` новая
  опция старта `state_max_age:` — мс, как `idle_timeout:`: состояние старше предела выбрасывается,
  и команда идёт полным `get_decision`; возраст считается от последнего полного чтения, `refresh`
  его не обновляет. Без команд процесс уходит, как только состояние устарело: таймаут процесса —
  меньшее из `idle_timeout:` и остатка до предела, и память ноды держит ПДн не дольше
  `state_max_age:`, а не `state_max_age + idle_timeout`; такой уход — `[:es, :aggregate, :process,
  :stop]` с `reason: :idle`, как уход по простою. У агрегата с ПДн в событиях (поле с
  `subject:` у кодека) по умолчанию 300 000, `:infinity` — `ArgumentError` на старте; у агрегата
  без ПДн — `:infinity`, поведение прежнее. При `enabled: false` опция не действует.
  `format_status/1` процесса агрегата с ПДн отдаёт в отчёт о падении и `:sys.get_status/1` вместо
  состояния тип, `aggregate_id` и версию, вместо последнего сообщения — модуль команды; `reason` и
  стек — как есть: аргументы кадра исключения печатают отчёт процесса, отчёт супервизора и exit
  вызывающего, и ПДн в них скрывает только `Inspect` Prim — извлечённое значение остаётся открытым.
  Правка нужна агрегату с ПДн, которому нужен другой предел:
  - было: `config :my_app, Account.Process, enabled: true`;
  - стало: `config :my_app, Account.Process, enabled: true, state_max_age: 60_000`.

  И helper'ам `decide` / `evolve` / `project`, принимающим извлечённое ПДн-значение
  (`docs/rules/app/23-personal-data.md`, «Вывод», SHOULD):
  - было: `defp put_phone(state, phone) when is_binary(phone)`, вызов `put_phone(state, Phone.value(p))`;
  - стало: `defp put_phone(state, %Phone{} = phone)`, вызов `put_phone(state, p)`.

  Ротация KEK встроенной реализации (`docs/rules/23-personal-data.md`, «Перевёртка и статус»;
  runbook — `docs/rules/app/23-personal-data.md`, «Ротация KEK»). Новый KEK раньше оборачивал бы
  только новые ключи, а старый нельзя было удалить, пока под ним живые ключи, и их числа не было
  видно. Теперь `Core.Es.Personal.KeyStore.Pg.rewrap/1` перевёртывает живые ключи под нетекущими
  версиями на `current_kek:` пачками (`batch_size:`, по умолчанию 500) в своих транзакциях и
  возвращает их число; повторный запуск продолжает с места остановки. `status/0` — живые ключи по
  версиям KEK, следы не в счёт. Оператору — `mix es.personal.rewrap [--batch-size N]`: статус до и
  после и прогресс после каждой пачки; в релизе — обе функции из задачи релиза через `bin/my_app
  eval`. Правка нужна только приложению, которое вводит новый KEK:
  - было: KEK один, `keks: %{1 => …}, current_kek: 1`;
  - стало: выкладка `keks: %{1 => …, 2 => …}` → выкладка `current_kek: 2` → `mix es.personal.rewrap`
    → когда под версией 1 ноль и истекли копии — `keks: %{2 => …}`.

  Секрет индекса не ротируется (ADR-0077): в `docs/rules/app/23-personal-data.md`, «Секрет
  индекса», — новая норма приложения. Его хранят и копируют наравне с KEK, а при компрометации
  резервы ключей из ПДн переводят на новую область ключа: новый секрет поверх прежних резервов
  ломает их поиск и уникальность. Правка нужна только при компрометации секрета:
  - было: замена `index_secret:`;
  - стало: прежний `index_secret:`, новая область ключа с `personal: true` и перевод резервов.

  Метрики хранилища ключей (`docs/rules/21-observability.md`, «Рекомендованные алерты»).
  Раньше вызовы порта и исходы расшифровки были видны только в telemetry фасада
  `Core.Es.Personal.Port`. Теперь `Core.Es.PromEx` в группе `:es_aggregate_event_metrics` строит
  `es_personal_call_total{op, result}`, гистограмму `es_personal_call_duration_<unit>{op, result}`
  и `es_personal_open_total{outcome}`; метрики эмитит фасад, поэтому своя реализация порта
  получает их без правок. Меток с идентификаторами субъекта, ключа и агрегата нет. Своды
  рекомендуют алерты `EsPersonalUnreadable` (рост `outcome="unreadable"`) и `EsKeyStoreErrors`
  (рост `result="error"`) с PromQL и действием оператора. Правка нужна только приложению с ПДн
  в событиях:
  - было: алертов на хранилище ключей нет;
  - стало: оба алерта из `deps/core/docs/rules/21-observability.md` с действием из
    `deps/core/docs/rules/app/21-observability.md`, «Алерты event sourcing».

  Подписчик того же приложения — `Core.Es.Event.Message.load/2` (`docs/rules/23-personal-data.md`,
  «Подписчик того же приложения»; `docs/rules/app/23-personal-data.md`, «Интеграция»). Раньше
  подписчик на топик `<Aggregate>.Outbox` разбирал тело сам — `Jason.decode` и `codec.load`, — а на
  теле с ПДн-полем `{"$pd": "<строка>"}` такой разбор даёт `:sealed_personal_value`. Теперь
  `Core.Es.Event.Message.load(family, %Core.Mq.Message{})` → `Core.PubSub.decode_result(Es.Event.t())`
  разбирает тело, расшифровывает все `$pd` сообщения одним вызовом `open` и грузит событие с
  апкастом: уничтоженный ключ — событие с `%Destroyed{}`, сбой хранилища ключей — `{:error, _}`
  (повтор), тело не JSON или tombstone (`:invalid_body`, `ns: :es`), нечитаемое значение, ошибка
  `load` и `:upcast_raised` — `{:reject, _}` (DLQ). `Core.Mq.Dlq.Reader` и возврат из `:failed`
  идут тем же `from_message`. Правка нужна подписчику на события своего приложения с ПДн:
  - было: в `from_message` свой `Jason.decode(message.body)` и `InCodec.load(Order.Event, wire)`;
  - стало: `from_message: &Core.Es.Event.Message.load(Order.Event, &1)`, а `on_message` на
    `%Destroyed{}`, когда реакции нужно само ПДн, — `{:skip, reason}`.

  Read-модель проекций после уничтожения ключа (`docs/rules/22-projections.md`, «Персональные
  данные»; `docs/rules/19-testing.md`, «Проекции»; ADR-0079). Раньше строку read-модели,
  записанную до уничтожения, проекция не перечитывала, и ПДн в ней оставались открытыми бессрочно.
  Теперь проекция объявляет событие уничтожения ключа `Core.Es.Personal.Event.KeyDestroyed` в
  `events:` и по нему чистит ПДн субъекта: пачка читает поток `"core.subject"`, а `await/3` получает
  clause `await(Core.Es.Personal, %Core.Es.Personal.SubjectID{}, timeout)`. Для прямого `project/1`
  в тесте — `Core.Es.Personal.Test.key_destroyed(subject_id, by:, at:)`: событие в той форме, в
  какой его пишет `destroy_key/3`. Кеш View с ПДн без TTL и чистка таблиц read-модели в usecase
  уничтожения — MUST NOT (`docs/rules/app/16-caching.md`, `docs/rules/app/23-personal-data.md`).
  Правка нужна каждой проекции с событием, у которого есть поле `subject:`:
  - было: `events: [Account.Event.HolderSet]`, строка владельца остаётся после уничтожения ключа;
  - стало: `events: [Account.Event.HolderSet, Core.Es.Personal.Event.KeyDestroyed]`, clause
    `project(%Core.Es.Personal.Event.KeyDestroyed{aggregate_id: subject})` удаляет строку субъекта
    или зануляет её ПДн-колонки, а на `%Destroyed{}` пишется не ПДн; у read-модели без ПДн —
    `personal: false`.

  Резерв ключа из ПДн (`docs/rules/13-repos.md`, «Резервы ключей»;
  `docs/rules/app/23-personal-data.md`, «Usecase уничтожения», «Идентификатор субъекта»; ADR-0077).
  Раньше резерв ключа хранил в `es_key_reservations` значение `to_key/1` открытым, и email или
  телефон оставались в копиях базы и WAL-архиве навсегда. Теперь модуль ключа
  `use Core.Es.KeyReservation, …, personal: true` кладёт в `key` строки `text[]` из одной строки
  индекса, который считает порт хранилища ключей над областью и частями `to_key/1`, одинаково на
  записи и в `find/2`. `append` считает индексы всех шагов `{:reserve, value}` пачки одним вызовом
  порта до записи резервов; сбой хранилища — `{:error, %Error{kind: :app}}` с откатом, без повтора
  `Es.Transact`. `find/2` ищет по открытому значению и отдаёт `Agg.ID.t() | nil`, сбой хранилища —
  `Core.Exc`. Модули без флага работают как раньше. Снимает резерв субъекта событие
  агрегата-владельца с ответом `:release` в транзакции `destroy_key/3` (MUST), после чего ключ
  свободен; идентификатор из ключа из ПДн — MUST NOT. Правка нужна только модулю ключа из ПДн, и
  только на области без записанных резервов — существующая область переводится новой `scope:`:
  - было: `use Core.Es.KeyReservation, scope: "user.email", event: User.Event, id: User.ID,
    code: :email_taken`, usecase уничтожения резерв не снимает;
  - стало: та же опция с `personal: true` на новой области и событие-акт уничтожения с
    `def reservation(%Event.Forgotten{}), do: :release` в транзакции `destroy_key/3`.

- **Возраст неподтверждённого сообщения Stream — gauge `mq_reader_pending_age_seconds`** (норма —
  `docs/rules/21-observability.md`, «Возраст неподтверждённого сообщения Stream»). Раньше
  застрявшего подписчика Stream было видно только по `mq_reader_pending` (0|1): флаг не говорит,
  сколько сообщение ждёт, а алерт на нём горел бы и на штатной обработке. Теперь polling-группа
  `stream_readers:` у `Core.Mq.PromEx` отдаёт ещё и `<prefix>_mq_reader_pending_age_seconds{component,
  topic}` — сейчас минус timestamp чанка, который брокер ставит при записи; пустой `pending` — 0, и
  на тихом топике gauge не растёт. `Core.Mq.Stream.Reader.info/1` отдаёт `pending_ts` — timestamp
  чанка сообщения в `pending` (мс Unix-времени) или `nil`. В своде — рекомендованный алерт
  `MqStreamReaderPendingOld`. Правка нужна только приложению, которое заводит алерт:
  - было: алерта на застрявшего подписчика Stream нет;
  - стало: `max by (component, topic) (my_app_prom_ex_mq_reader_pending_age_seconds) > <порог>`.

- **Внешний вызов — `Core.External.call(system, operation, fun, outcome: classify)`** (норма —
  `docs/rules/21-observability.md`, «Где ставить span» и «Рекомендованные алерты»;
  `docs/rules/app/21-observability.md`, «Внешние вызовы»). Раньше словаря span'ов и метрик вызова
  внешней системы не было, и каждый адаптер писал телеметрию своим кодом или не писал её вовсе.
  Теперь обёртка ставит span `<system> <operation>` вида `:client` словаря `Core.Otel.External`
  (`core.external.*`, `peer.service`), `:telemetry.span/3` `[:external, :call]` и метрики плагина
  `Core.External.PromEx` — `external_call_duration_milliseconds` и `external_call_total` по
  `system`, `operation`, `outcome`; результат `fun` возвращается без изменений. Исход
  (`:ok | :timeout | :down | :rejected`) определяет классификатор вызывающего; исключение — исход
  `exception` и повторный `raise` — в telemetry это `:stop` с `outcome: :exception`, а не событие
  `:exception`; текст исключения в span не уходит. Фасад `Core.Otel` получил
  `record_exception/3` и `record_failure/1`. В своде — алерты `ExternalCallFailing` и
  `ExternalCallSlow`; app-ярус требует вызов систем через обёртку. Правка потребителя:
  - было: `Core.Otel.span("charge", [], fn -> Gateway.charge(payment) end)` или вызов без телеметрии;
  - стало: `Core.External.call(:payment_gateway, :charge, fn -> Gateway.charge(payment) end,
    outcome: &Gateway.outcome/1)` и `Core.External.PromEx` в `MyAppApp.PromEx.plugins/0`.

### Изменения контракта макросов

- **`today!/0` у `use Core.Prim.Date` сужает результат до struct Prim** (норма —
  `docs/rules/20-agreements.md`, «Генерируемые функции»). Раньше `today!/0` шёл через
  `Core.Result.unwrap!/1`, и компилятор потребителя видел результат `dynamic()`. Теперь он, как
  `now!/0` у `use Core.Prim.DateTime`, разбирает `today/0` сам и поднимает `Core.Exc`: опечатка в
  поле результата — предупреждение сборки потребителя. Правка нужна только коду, который читал у
  результата несуществующее поле:
  - было: `Day.today!().valeu` собирался молча и падал `KeyError` в рантайме;
  - стало: предупреждение `unknown key .valeu` на сборке — поле `value`.

- **Опция `personal:` у Prim и `subject:` у поля `Payload`** (норма — `docs/rules/11-domain.md`,
  «Prim (value object)»; `docs/rules/23-personal-data.md`). `use Core.Prim` и все обёртки
  (`Prim.String` / `Integer` / `Decimal` / `UUID` / `DateTime` / `Date` / `Compose`) принимают `personal:` — булеву, по умолчанию `false`; не-булево значение —
  `CompileError`. `Prim.Compose` наследует признак от базы, `personal: false` поверх персональной
  базы — `CompileError`, как у `sensitive:`. `use Core.Prim` занимает в модуле имя
  `__domain_personal__/0`: своя функция с этим именем в Prim-модуле переименовывается.

  `subject:` у поля `Core.Es.Event.Payload` (норма — `docs/rules/23-personal-data.md`, «Поле
  нагрузки события (`subject:`)»): `:aggregate_id` или имя поля той же нагрузки. `CompileError`:
  - у любой нагрузки, с ПДн и без, — wire-ключ поля, начинающийся с `$` (форма `{"$pd": …}`
    зарезервирована): было `name: [prim: …, wire: "$name"]`, стало — ключ без `$`;
  - только при ПДн — персональный Prim на поле `prim:` / `list: [prim:]` без `subject:` (было
    `phone: [prim: Phone]` с `Phone` `personal: true`, стало `phone: [prim: Phone, subject: …]`);
    субъект — не `Prim.UUID` и не `Prim.Compose` над ним (у `:aggregate_id` проверяет
    `use Core.Es.Event` по `aggregate_id:`); поле с `subject:` в роли субъекта; `subject:` на
    несуществующее поле или на само себя; обязательное ПДн-поле при необязательном субъекте.

  `subject:` у плагина сущности (`use Core.Codec.Plugin, fields:`) — `CompileError` «неизвестные
  ключи». `use Core.Es.Event.Payload` с полями `subject:` выводит `Inspect` без них — свой
  `@derive Inspect` в такой нагрузке снимается. `use Core.Es.Event.Codec` занимает в модуле имена
  `__es_subjects__/0` и `@es_subjects`.

  Зарезервированный тип агрегата `"core.subject"` (норма — `docs/rules/13-repos.md`, «Хранилище
  событий»; `docs/rules/23-personal-data.md`, «Уничтожение ключа субъекта»): `use Core.Codec.Facade`
  сам добавляет к `plugins:` кодек события уничтожения ключа `Core.Es.Personal.Event.Codec`, поэтому
  кодек потребителя с `type: "core.subject"` в том же фасаде — `CompileError` «тип агрегата
  объявлен дважды», с ПДн и без. Правка нужна только кодеку с этим типом: было
  `type: "core.subject"`, стало — свой тип агрегата.

  Новые проверки `use Core.Es.EventCompatCase` (норма — `docs/rules/14-events-outbox.md`,
  «Golden-фикстуры»; ADR-0078) — три новых теста в каждом тест-модуле совместимости:
  - персональный Prim в загруженной фикстуре текущего тега — только в поле верхнего уровня с
    `subject:`: ПДн во вложенной сущности поля без `subject:` сборка не видит, а case — провал;
  - у текущего тега с полем `subject:` есть уничтоженный вариант `destroyed/<тег>.json` — та же
    фикстура с `{"$pd": null}` на месте каждого ПДн-значения; было: одна фикстура
    `account.holder_set.json`, стало: рядом `destroyed/account.holder_set.json` — тело
    `Core.Es.Personal.Test.fixtures(event).destroyed`;
  - уничтоженный вариант грузится: у текущего тега — с `%Destroyed{}` в каждом поле `subject:`, у
    источника `upcasts:` — апкастом; вариант тега вне кодека или текущего тега без `subject:` —
    провал.

  Фикстура с ПДн — после расшифровки, шифротекст `{"$pd": "<строка>"}` в ней — провал с кодом
  `:sealed_personal_value`. Кодек событий в `event_codec:` / `aggregate:` должен экспортировать
  `__es_subjects__/0` — его порождает `use Core.Es.Event.Codec`.

  `snapshot:` у `use Core.Es.Aggregate.Repo.Pg` агрегата с ПДн в событиях (норма —
  `docs/rules/13-repos.md`, «Снапшоты»; ADR-0076): субъект ПДн-поля любого события кодека — поле
  нагрузки, а не `:aggregate_id`, — `CompileError` с перечнем полей: снапшот держал бы под одним
  ключом ПДн нескольких субъектов. Правка нужна только такому репозиторию: было
  `snapshot: [every: 100]`, стало — без `snapshot:`.

  Опция `personal:` у `use Core.Es.Projection` (норма — `docs/rules/22-projections.md`,
  «Персональные данные»; ADR-0079) — только `false`: read-модель ПДн не держит. `CompileError`:
  - событие из `events:` с полем `subject:`, а в `events:` нет `Core.Es.Personal.Event.KeyDestroyed`
    и нет `personal: false`, — было `events: [Account.Event.HolderSet]`, стало — событие
    уничтожения ключа в `events:` с clause `project/1` или `personal: false`;
  - событие уничтожения ключа вместе с `personal: false`;
  - `personal:` не `false` или `personal: false` у проекции без событий с полями `subject:`.

  Новые проверки `use Core.Es.ProjectionCase` (норма — `docs/rules/19-testing.md`, «Проекции») —
  два новых теста в каждом тест-модуле проекции, на фикстурах событий с полями `subject:`:
  - `project/1` на уничтоженном варианте (`Core.Es.Personal.Test.destroyed/2`) в savepoint с
    откатом перед открытым: открытый прошёл, а уничтоженный дал исключение или `{:error, _}` —
    провал;
  - `project/1` на фикстуре, затем на событии уничтожения ключа каждого её субъекта, затем поиск
    открытых строковых wire-значений ПДн-полей в строках таблиц, которые изменил прогон; находка —
    провал с таблицей, колонкой и полем; у `personal: false` поиск идёт сразу после фикстуры.

  Фикстуры события уничтожения ключа case не ищет — строит событие сам. Поиск видит только
  неизменённое строковое значение: склейку, нижний регистр и хеш перед записью он пропускает.

  Опция `personal:` у `use Core.Es.KeyReservation` (норма — `docs/rules/13-repos.md`, «Резервы
  ключей»; ADR-0077) — boolean, по умолчанию `false`; не-boolean — `CompileError`.
  `{:reserve, value}`, где `value` — Prim с `personal: true`, у модуля без флага — `ArgumentError`
  на `append` репозитория; Prim, вложенный в значение, проверка не видит.
  Правка нужна только модулю ключа, который резервирует персональный Prim: было — без опции,
  стало — `personal: true` на новой области.

## 0.15.1

### Новое

- **Идентификатор ошибки в обёртке 500** (решение — `docs/adr/0071-error-id-in-500-wrapper.md`;
  норма — `docs/rules/10-architecture.md`, «Граница HTTP»; `docs/rules/12-errors.md`, «Состав на
  границе HTTP»). Раньше идентификатор записи в службе учёта ошибок клиент мог получить только
  текстом `message` через `critical_message:`: поле в `data` требовало правки схемы обёртки в
  библиотеке. Теперь `Core.Web.ErrorMapper.map/2` и `by_status/2` принимают опцию `error_id:`
  (строка или `nil`), а обёртку 500 собирает новая публичная `Core.Web.ErrorMapper.critical/1`.
  С идентификатором обёртка 500 несёт его дважды — полем `data.errorId` и вторым предложением
  `message`: `"<шаблон>. Идентификатор ошибки: <id>"`, шаблон — `critical_message:` или константа
  маппера. Опцию учитывает только статус 500: 4xx, 401, 412, 422 и прочие 5xx отвечают как
  раньше; без `error_id:` (или с `nil`) обёртка прежняя, `data` пуст. Схема
  `Core.Web.Response.Schema.Error` описывает `data.errorId` необязательной строкой. Правка
  потребителя не нужна; потребитель, который дописывал идентификатор в `critical_message:`,
  переходит на опцию:
  - было: `map(reason, critical_message: "Произошла непредвиденная ошибка. Идентификатор ошибки: #{id}")`;
  - стало: `map(reason, error_id: id)` — тот же `message` и вдобавок `data.errorId`; обёртку 500
    вне `map/2` — `critical(error_id: id)`, в `ErrorJSON` — `by_status(500, error_id: id)`.

- **Отчёт о критической ошибке — `Core.Web.CriticalError.report(reason, stacktrace)`** (решение —
  `docs/adr/0071-error-id-in-500-wrapper.md`; норма — `docs/rules/21-observability.md`, «Отчёт о
  критической ошибке»). Раньше потребитель с Sentry писал отчёт сам: форму события по виду причины,
  группировку `%Error{}` и идентификатор ошибки, причём `Sentry.get_last_event_id_and_source/0` в
  keep-alive процессе отдавал id прошлого запроса. Теперь один вызов записывает событие асинхронно
  (`result: :none`) и возвращает идентификатор ошибки — `event_id` события этого вызова, 32 hex, —
  либо `nil`, если записи нет (пустой DSN, событие отброшено SDK). Исключение уходит событием
  исключения со stacktrace; `%Error{}` — сообщением «Прикладная ошибка API: <текст>» с fingerprint
  `"<ns>/<code>"` и `inspect/1` ошибки в доп. данных; прочий term — сообщением «Необработанная
  ошибка API» с `inspect/1` причины.

  `:sentry` — новая optional-зависимость `~> 14.0`: модуль собирается, только если SDK есть у
  приложения, потребитель без него собирает библиотеку как раньше. Потребитель на `:sentry` 13.x
  обновляет SDK до 14 вместе с библиотекой — иначе `mix deps.get` не сведёт версии. Свой отчёт
  потребителя обновление не ломает; переход на библиотечный — замена своего вызова SDK и разбора
  `get_last_event_id_and_source/0`: `Sentry.capture_exception(e, stacktrace: st)` + id из процесса →
  `error_id = Core.Web.CriticalError.report(e, st)`.

  Подключение у потребителя — норма свода потребителя: две точки ответа 500
  (`deps/core/docs/rules/app/15-web-api.md`, «FallbackController»), конфигурация SDK
  (`deps/core/docs/rules/app/21-observability.md`, «Служба учёта ошибок») и тест на тестовом режиме
  SDK (`deps/core/docs/rules/app/19-testing.md`, «Внешние зависимости»). Раньше каждый потребитель
  решал сам, что уходит в службу; теперь туда уходят только ответ 500 и падение процесса, а
  `Logger.error`, 503, доменные отказы и неудачная попытка задачи Oban, у которой попытки ещё есть, —
  нет. Потребитель, подключавший Sentry сам, правит:
  - `FallbackController` на уровне `:error` — `report(reason, nil)` и `critical(error_id: id)`;
    `ErrorJSON` на 500 — `by_status(500, error_id: report(reason, stack))`;
  - пустые ключи `SENTRY_*` — незаданные (пустой `SENTRY_DSN` иначе роняет старт), умолчания `SENTRY_ENVIRONMENT` — `config_env()`, `SENTRY_RELEASE` —
    версия из `mix.exs`;
  - было: `plug Sentry.PlugContext` / `use Sentry.PlugCapture` → стало:
    `plug Sentry.PlugContext, body_scrubber: nil`, без `PlugCapture`; контекст пользователя — только
    `id`;
  - было: `logs: [capture_log_messages: true, …]` → стало: `logs: [capture_log_messages: false,
    capture_excluded_domains: [:cowboy, :bandit]]`, без `level:`;
  - было: `oban: [capture_errors: true]` → стало: с `should_report_error_callback:` «только последняя
    попытка» в `config/runtime.exs`;
  - трейсинг Sentry (`traces_sample_rate`, `SpanProcessor`) снимается; для `trace_id` в событии —
    `opentelemetry_semantic_conventions` рядом с SDK трассировки.

## 0.15.0

### Ломающие изменения контракта

- **`mix mq.dlq.requeue` и `mix outbox.requeue` не стартуют приложение.** Раньше задача делала
  `app.start` и поднимала всё дерево потребителя: рядом с запущенным сервером команда падала на
  занятом порту метрик, а иначе на время команды стартовали лишние читатели брокеров и поллеры.
  Теперь задача загружает конфигурацию (`app.config`) и на время команды поднимает только
  репозиторий (`Ecto.Migrator.with_repo/2`) — так уже работает `Core.Mq.Dlq.Release.requeue/2`.
  Возвращённые записи забирает работающий узел. Правка потребителя не нужна, кроме двух случаев:
  репозиторий, который настраивается в `start/2` приложения, переносит настройку в
  `config/runtime.exs`; подменённая реализация `Core.Outbox.Repo` получает на время
  `mix outbox.requeue` только `Core.Config.dao/0` — без своих процессов и другого Ecto-репозитория.

- **Поле `version` события страницы событий — `aggregateVersion`** (решение —
  `docs/adr/0069-event-page-aggregate-version.md`). `to_wire/2` модуля с `use Core.Web.Event` и его
  OpenAPI-схема называют версию агрегата после события `aggregateVersion`: рядом с `aggregateId` и
  `type`, где живёт версия схемы события, голое `version` читалось как версия самого события.
  Значение прежнее — целое от 1, поле обязательное. Код приложения правится, только если он читает
  поле из результата `to_wire/2`: `wire.version` → `wire.aggregateVersion`. Ломает wire клиента
  страницы событий — сверить с клиентом до выката: `version` → `aggregateVersion` в JSON и в схеме
  события OpenAPI-документа.

### Новое

- **Форма результата в типах — через `Core.Result`** (решение — `docs/adr/0070-result-form-in-typespecs.md`;
  норма — `docs/rules/20-agreements.md`, «Форма результата»). Раньше имён `Core.Result` требовал
  только локальный `@type`, а в `@spec` пропись была разрешена — и две формы одного контракта
  жили рядом, в том числе в своде потребителя. Теперь `@spec`, `@callback` и `@type` пишут
  результат типами `Result.t(a)`, `Result.t(a, e)`, `Result.unit()`, `Result.unit(e)`; параметр,
  совпадающий с умолчанием, не пишется. Таплом остаются форма с третьим вариантом (`{:skip, _}`) и
  объединение unit с valued. Спеки библиотеки и таблицы возвратов свода (`13-repos.md`,
  `app/10-architecture.md`, «Usecases») переведены; поведение не менялось.

  Норму проверяет новый скрипт `deps/core/scripts/spec_lint.exs` — шаг `spec-check` пайплайна
  потребителя после `layout-check` (`deps/core/docs/rules/app/20-agreements.md`, «Пайплайн
  проверок»): цель в `Makefile` и хук в `.pre-commit-config.yaml` вызывают
  `elixir deps/core/scripts/spec_lint.exs`. Скрипт сканирует `lib/**` и `test/support/**` и на
  каждое нарушение печатает замену. Как править:
  - `{:ok, T} | {:error, Error.t()}` → `Result.t(T)`, `{:ok, term()} | {:error, Error.t()}` →
    `Result.t()`;
  - `:ok | {:error, Error.t()}` → `Result.unit()`;
  - причина не `%Error{}`: `{:ok, T} | {:error, R}` → `Result.t(T, R)`, `:ok | {:error, R}` →
    `Result.unit(R)`; несколько причин — `Result.unit(:locked | Error.t())`;
  - в модуль, где появился `Result.*`, — `alias Core.Result`; ставший лишним `alias Core.Error`
    удаляется (иначе предупреждение `unused alias`).

## 0.14.0

### Ломающие изменения контракта

- **Обёртка ответа `Core.Web.Response`: `status` и строковый `code` из `%Error{}`** (решение —
  `docs/adr/0062-response-wrapper.md`, `code` доменной ошибки — `docs/adr/0067-error-code-with-ns.md`;
  норма — `docs/rules/10-architecture.md`, «Граница HTTP»; `docs/rules/12-errors.md`, «Состав на
  границе HTTP»; `docs/rules/app/12-errors.md`, «Словарь `ns`»; `docs/rules/app/15-web-api.md`).
  Раньше тело было `{code: <int>, messages: [...], data}`, а код ответа — число из словаря
  `Core.Web.Response.Code` или `Core.Enum` потребителя, грубо дублирующее код `%Error{}`. Теперь —
  форма, которую уже читает общий фронт: успех `{status: "ok", data}` (пустой — `data: %{}`),
  ошибка `{status: "error", data, code, message}`, где `code` — `"<ns>/<code>"` доменной ошибки
  (`"account/not_found"`: `not_found` есть в каждом каталоге, и без `ns` клиент не различит, чего
  нет; нового поля под `ns` обёртка не получает), `"internal_error"` на 500, `"not_authorized"`
  на 401 и имя статуса на 4xx ошибки, не дошедшей до контроллера. HTTP-статусы и тексты маппера
  не менялись. Правка потребителя:
  - `success()` → `%{status: "ok", data: %{}}`, `success(data)` → `%{status: "ok", data: data}`;
    `success(data, messages)` удалён — предупреждения кладутся в свой `data`;
  - `error(code, text | [texts])` → `error(code, text)` / `error(code, text, data)`: `code` — атом
    константы границы (строка — `FunctionClauseError`), текст — одна строка; доменную ошибку
    собирает новая `error(%Error{kind: :domain})` — код `"<ns>/<code>"`, текст и состав
    `Error.many`;
  - `page_data/2` → `%{items, total}` вместо `%{count, items}`; своя схема страницы в OpenApiSpex
    удаляется, страница описывается `Core.Web.Response.Schema.page/1` (пункт о
    `Core.Web.Response.Schema` ниже);
  - `Core.Web.ErrorMapper.map/2` → `{status, body, level}` вместо `{status, code, text, level}`:
    `body` — готовая обёртка, fallback-контроллер отправляет её как есть
    (`conn |> put_status(status) |> json(body)`). Своя клоза маппера:
    `{429, :error, err.message, :debug}` → `{429, Core.Web.Response.error(err), :debug}`;
  - состав `Error.many` собирает маппер: на доменных строках — `data.errors: [%{code, message}]`,
    `code` элемента — `"<ns>/<code>"`.
    Ветка fallback-контроллера `if code == :domain_error, do: Error.messages(error)` удаляется;
  - тесты контроллеров: `%{"code" => 2, "messages" => [m]}` →
    `%{"status" => "error", "code" => "<ns>/<код>", "message" => m}`, `%{"code" => 0, "data" => d}` →
    `%{"status" => "ok", "data" => d}`;
  - `ns` каталога стал частью HTTP-контракта: после первого релиза приложения его, как и коды,
    менять нельзя (`docs/rules/app/12-errors.md`);
  - ответ 202 (`{id, version}`) — в обёртке `Response.success/1`, 204 — по-прежнему без тела.
  - `ErrorJSON` делегирует `Core.Web.ErrorMapper.by_status/2`: своя карта статусов отдавала
    `"internal_error"` на 400 и 415, а клиент читает этот код как сбой сервера. На 4xx, кроме 401
    (подпункт ниже), `code` — имя статуса (`"bad_request"`, `"unsupported_media_type"`, …), текст —
    фраза статуса, статус вне таблицы Plug — как 400; на 5xx — `"internal_error"` и шаблон маппера.
    `def render("404.json", _), do: …; def render(_, _), do: Response.error(:internal_error, …)` →
    `def render(_template, %{status: status}), do: Core.Web.ErrorMapper.by_status(status)`.
  - 401 уходит одной константой на всех путях отказа (`docs/adr/0068-boundary-responses-outside-map.md`):
    `by_status(401)` отдаёт `"not_authorized"` и текст маппера (а не `"unauthorized"` /
    «Unauthorized»), опция `unauthorized_message:` есть и у `by_status/2`; тело 401 плага
    аутентификации собирает новая `Core.Web.ErrorMapper.unauthorized/1`.
    `json(conn, Response.error(:not_authorized, "Не авторизован"))` в плаге →
    `json(conn, Core.Web.ErrorMapper.unauthorized())` (своя константа — с той же
    `unauthorized_message:`, что у маппера приложения);
  - `Response.error/2,3` не принимает кодом `nil`, `true` и `false` — `FunctionClauseError`, а не
    `"nil"` / `"true"` / `"false"` в `code`;
  - `Response.error/1` берёт текст из `message` доменной ошибки, а не fallback `"<ns>/<code>"`:
    пустой `message` у доменной ошибки больше не собирается (пункт про `Core.Error` ниже).

  В `app/00-index.md` — строки устаревших форм: тело `{code, messages, data}` и словарь кодов
  ответа, `success/2`, четвёрка `ErrorMapper.map/2`, страница `{count, items}`, свой литерал 401 в
  плаге аутентификации.
- **`Core.Error`: `message` доменной ошибки не может быть пустым** (норма —
  `docs/rules/12-errors.md`, поле `message`). Норма и раньше требовала `message` у `:domain`, но
  сборка проверяла только наличие ключа, и `nil` / `""` уходили клиенту в обёртке текстом
  `"<ns>/<code>"` — тем же, что в `code`. Теперь `Error.domain(..., message: "")` с литералом —
  `CompileError`, с динамическим attrs (и у доменного контейнера `Error.many`) — `ArgumentError`.
  `Error.app` и прикладной контейнер по-прежнему принимают пустой `message`. Правка потребителя:
  `Error.domain(code: :x, ns: :y, message: nil)` → осмысленный текст для клиента; если текста нет,
  ошибка, вероятно, прикладная — `Error.app`.
- **`Core.Pagination.Result`: поле `count` → `total`.** Страница называла размер всей выборки
  иначе, чем ответ API (`data.total`), и `Response.page_data/2` переименовывал поле на границе.
  Теперь имя одно от репозитория до клиента. Затрагивает всех, кто разбирает страницу: `page/4`
  репозитория, `page_stream/4`, `Core.Es.Store`. Правка потребителя:
  `%Pagination.Result{items: items, count: n}` → `%Pagination.Result{items: items, total: n}`,
  `page.count` → `page.total`; `Pagination.Result.new/2` и `empty/0` — без изменений. В
  `app/00-index.md` — строка устаревшей формы вместе со страницей `{count, items}`.

### Новое

- **Ответ 422 на ошибку разбора запроса по OpenAPI — `Core.Web.ErrorMapper.cast_errors/2`**
  (решение — `docs/adr/0068-boundary-responses-outside-map.md`; норма —
  `docs/rules/10-architecture.md`, «Граница HTTP»; `docs/rules/app/15-web-api.md`,
  «FallbackController»). Раньше 422 от `OpenApiSpex.Plug.CastAndValidate` уходил форматом
  OpenApiSpex мимо обёртки или через `by_status(422)` кодом `"unprocessable_entity"` без нарушений,
  и приложения придумывали свой код и склейку текстов. Теперь `cast_errors(errors)` →
  `{422, обёртка, nil}`: `code` — `"invalid_params"`, `message` — константа (опция
  `invalid_params_message:`), `data.errors` — `[%{code: "<reason>", message: <текст с путём поля>}]`
  (`"missing_field"`, `"invalid_type"`, …). Неудавшаяся составная схема (`anyOf` / `oneOf`) —
  один элемент `"any_of"` / `"one_of"` на её путь, без названий схем и без нарушений её ветвей:
  без discriminator библиотека не знает, какая ветвь своя, и нарушения чужих ветвей клиент принял
  бы за настоящие. Точную раскладку даёт discriminator на объекте с полем, которое выбирает ветвь
  (`docs/rules/app/15-web-api.md`, «Schemas», SHOULD). Функция есть, только если `open_api_spex` был у
  приложения при сборке `core`. Правка потребителя: плаг `render_error:` →
  `{status, body, _} = Core.Web.ErrorMapper.cast_errors(List.wrap(errors))` и
  `conn |> put_status(status) |> json(body)`; свой код и склейка `"; "` удаляются. В
  `app/00-index.md` — строка устаревшей формы.

- **Подписи событий `Core.Labels.*`: название и сведения события для человека** (решение —
  `docs/adr/0063-labels-subsystem.md`; механизм — `docs/rules/11-domain.md`, «Подписи»; нормы
  приложения — `docs/rules/app/11-domain.md`, «Подписи»). Раньше приложение, показывающее события
  агрегата человеку, держало название по тегу и подписи полей у себя или на клиенте, и они молча
  расходились с доменом при каждом новом событии и поле. Теперь подписи объявляются в домене рядом с
  тем, что называют, отдельными `use` после основного, и сборка не проходит, пока решения нет по
  каждому полю:
  - `use Core.Labels.Event, title:` в модуле события после `use Core.Es.Event`; у нагрузки-Prim —
    ещё `payload:` (подпись нагрузки);
  - `use Core.Labels.Fields, labels:` в нагрузке `Core.Es.Event.Payload` после её `use`: по каждому
    полю подпись или `:hidden`; нагрузка-struct события с названием без него не собирается;
  - struct без спеки полей — нагрузка с ручным плагином кодека, вложенный struct, вариант
    семейства — объявляет у `use Core.Labels.Fields` спеку видимых полей `fields:` на языке плагина
    по полям плюс вид `text:` (захват функции арности 1); спека и у нагрузки, и в `fields:`, видимое
    поле без спеки, спека скрытого или лишнего поля — `CompileError`. `Core.Labels.Fields.paths/1`
    отдаёт подписи видимых полей типа по пути поля, без значения;
  - `use Core.Labels.Values, labels:` в Enum после `use Core.Enum`: подпись каждого значения;
    порождает `label/1` (только значения Enum, иное — `FunctionClauseError`) и `labels/0` — пары в
    порядке `values/0`;
  - `Core.Labels.Details.build/1` — событие → `{название, сведения}`; сведение —
    `%{label, kind, value}` с видом `:text`, `:number`, `:date`, `:datetime`, `:group`, `:list` по
    спеке поля и значением-Prim без дампа; поле `enum:` — `:text` с подписью значения, `text:` —
    результат функции; вложенный struct и вариант семейства (`union:`) — `:group` своих сведений,
    список — `:list` из элементов `%{kind, value}` без подписи; Prim-композит — вид базового Prim.
  - нагрузка «было → стало» объявляет вместо `labels:` одну подпись изменения
    `use Core.Labels.Fields, change:` и выходит в сведения одним сведением
    `%{label, kind: :change, old, new}` со сторонами `%{kind, value}` без подписи. Вид значения у
    `Core.Es.ValueChanged` — из его `type:`, у ручного struct'а с полями `old_value` / `new_value` —
    из `value:` на языке спеки `fields:`; `labels:` вместе с `change:`, ручной struct без `value:`,
    `value:` у `Core.Es.ValueChanged` или без `change:`, поле struct'а изменения вне `old_value` /
    `new_value` (в сведения оно не выходит) — `CompileError`;
  - `use Core.Labels.ID, kind:` в Prim-идентификаторе после `use Core.Prim.*` — вид id в сведениях:
    `:ref` (`entity:` — вид записи атомом, `resolver:`) — `%{kind: :ref, entity, value: id}`, `:user`
    (`resolver:`) — `%{kind: :user, value: id}`, `:id` — `:text` с id; опция не своего вида и
    отсутствие обязательной — `CompileError`. Prim-идентификатор без вида в сведениях —
    `ArgumentError` с именем модуля;
  - `use Core.Labels.Text, with:` в Prim после `use Core.Prim.*` — Prim выходит `:text` с результатом
    функции (захват арности 1), в том числе внутри Prim-композита; вместе с `Core.Labels.ID` —
    `CompileError`;
  - свободная map'а с id в ключах подписывается `[label:, key:, value:]` и выходит `:list` из групп
    «ключ — значение»; подписи map'ы у поля, которое не map'а, и ключ вне трёх — `CompileError`;
  - `Core.Labels.Refs.get/2` — словарь ссылок: страница событий (`Core.Pagination.Result`), список
    или событие и контекст → `{:ok, %{id => имя | nil}}`. Id видов `:ref` и `:user` находятся у
    автора события и на любой глубине нагрузки — struct'ы, ключи и значения map'ы, списки,
    семейство, композит; в даты, decimal и Prim без вида id сборщик не спускается; скрытые поля
    (`:hidden`) не обходятся — у struct'а с `use Core.Labels.Fields` только видимые поля, у
    изменения `old_value` / `new_value`, — и id, который в сведения не выходит, резолвер не получает,
    а его отказ страницу не роняет. Не обходится и значение `text:` — поле, `list: [text: …]`,
    значение изменения `value: [text: …]` / `[list: [text: …]]`: оно выходит текстом функции, и id в
    нём ссылкой не выходит; словарь не шире сведений. Резолвер —
    модуль из `resolver:`, реализующий `Core.Labels.Resolver` (`get_names(ids, context)`), —
    вызывается один раз на группу id пачкой; без id с резолвером — `{:ok, %{}}` без вызовов, отказ
    резолвера — итог;
  - `use Core.Labels.CompletenessCase, otp_app: :my_app` — ратчет полноты, один тест-модуль на
    приложение: сам находит кодеки событий и плагины семейств среди модулей приложения и требует
    название у каждого события, автора-учётную запись у каждого события, решение по полям у каждого
    struct'а, достижимого из нагрузки, подписи у каждого Enum, вид у каждого Prim-идентификатора и
    совпадение спеки `fields:` варианта семейства со спекой его плагина. Автор проверяется, потому что
    событие страницы событий с подписями (`labels: true` требует `user_ref:`) дампит автора ссылкой
    на учётную запись с именем из словаря ссылок и без имени падает `ArgumentError`, а словарь находит
    только id с резолвером: Prim из `by:` события MUST нести `use Core.Labels.ID, kind: :user,
    resolver: …` (было: автор без объявления, `kind: :id` или `kind: :ref` — ссылка на запись, а не
    учётную запись → стало: `kind: :user` с резолвером учётных записей). Пустой обход — провал;
    провал перечисляет все пробелы с модулем и полем. Свой тест полноты переносится на него:
    числовые нижние границы и перечень кодеков удаляются;
  - название и сведения на wire — событие страницы событий с `labels: true` (пункт о
    `Core.Web.Event` ниже).

  Подключение по желанию: модуль без объявлений собирается как прежде. Потребитель со своей
  подсистемой подписей переходит переименованием: `MyApp.Labels.Event` → `Core.Labels.Event`,
  `MyApp.Labels.Fields` → `Core.Labels.Fields`, `MyApp.Labels.Values` → `Core.Labels.Values`,
  `MyApp.Labels.Details` → `Core.Labels.Details`, `MyApp.Labels.Id` → `Core.Labels.ID`,
  `MyApp.Labels.Text` → `Core.Labels.Text`, свой сборщик словаря ссылок и behaviour резолвера →
  `Core.Labels.Refs.get/2` и `@behaviour Core.Labels.Resolver` с колбэком `get_names/2`; вид записи
  — атомом вместо camelCase-строки (`entity: "stockItem"` → `entity: :stock_item`); ошибки сборки
  объявлений — `CompileError` вместо `ArgumentError`; свой дамп сведений в презентере события — см.
  переход в пункте о `Core.Web.Event`. Старую подсистему сборка снять не вынуждает: подписи
  проверяются только у модуля, где `use Core.Labels.*` уже поставлен, и `MyApp.Labels.*` собирается
  рядом с `Core.Labels.*` молча — её модули и вызовы удаляются вручную (строка устаревшей формы в
  `app/00-index.md`). Новый раздел яруса потребителя
  `app/11-domain.md`, «Подписи», действует только на приложение, отдающее сведения событий; ручные `label/1` / `labels/0` у Enum в нём — MUST NOT,
  строка таблицы `@moduledoc` подписью не служит, вид объявлен у каждого Prim-идентификатора,
  достижимого из сведений, автор событий — учётная запись (`kind: :user` с резолвером). В
  `app/13-repos.md`, «Страница потока», — страница событий уходит со словарём ссылок, его собирает
  тот же usecase одним `Refs.get/2`, резолвер — `Query` контекста-владельца записи. В `app/19-testing.md`, «Ратчеты», — приложение, отдающее сведения
  событий, подключает `Core.Labels.CompletenessCase` в `test/my_app/labels/completeness_test.exs`.

- **Событие страницы событий `Core.Web.Event`** (решение —
  `docs/adr/0066-event-page-event-absorbs-details-wire.md`; норма — `docs/rules/app/15-web-api.md`,
  «Событие страницы событий»). Раньше приложение со страницей событий писало презентер события
  руками, и копии у приложений расходились только формой автора. Теперь его даёт
  `use Core.Web.Event, codec:, user_ref: [dump:]` в модуле приложения: порождает `to_wire/2` —
  событие и словарь ссылок страницы → `%{id, aggregateId, version, type, payload, at, by}`. Поля
  конверта — дампом `codec:` (внешний профиль кодека), `version` — версия агрегата после события,
  ключи нагрузки — camelCase, id в нагрузке — строки дампа без подмены ссылками. `by` без
  `user_ref:` — дамп id, с ним — результат `dump:` (захват «дамп id, имя → map» арности 2) от дампа
  id и имени из словаря ссылок; автор вне словаря — `ArgumentError`. Нет `codec:`, `codec:` без
  `dump/1`, неизвестная опция, `user_ref:` без `dump:` или с неизвестной опцией, `dump:` не захватом
  арности 2 — `CompileError`.

  `labels: true` (по умолчанию `false`) добавляет `title` и `details` — название и сведения события
  (`Core.Labels.Details.build/1`) для JSON: вид — строкой, число — строкой с десятичной точкой, текст
  и даты — дампом `codec:`, ссылка на запись — `%{entity, id, name}` с видом записи в camelCase,
  ссылка на учётную запись — результат `dump:` той же `user_ref:`, что у `by`, изменение —
  `%{label, kind: "change", old, new}`; у элемента списка и стороны изменения `label` нет; id вне
  словаря ссылок — `ArgumentError`. Профиль кодека и ссылка на учётную запись объявляются один раз
  на событие и сведения, поэтому автор события и учётная запись в сведениях не расходятся формой.
  `labels:` не boolean и `labels: true` без `user_ref:` — `CompileError`.

  Если у приложения есть `open_api_spex` (проверка — при раскрытии `use`), тот же `use` делает модуль
  схемой события (`schema/0`), и страница событий описывается
  `Response.Schema.page(MyAppWeb.Schemas.Event)`. Название — последний сегмент имени модуля, объект
  открытый, все поля обязательны: `type` — строка без перечисления, `version` — целое от 1,
  `payload` — схема без типа, nullable, `at` — `date-time`, `by` — строка без `user_ref:` и модуль
  схемы `user_ref: [schema:]` с ним. При `labels: true` — ещё `title` и `details`: схема сведений —
  вложенный модуль `Detail` (`oneOf` по видам с дискриминатором `kind`, название `<Имя>Detail`), схемы
  видов — его модули `Text` … `Change` (`<Имя>DetailText`, …). `user_ref: [schema:]` при
  `open_api_spex` обязательна: без неё или `schema:` без `schema/0` — `CompileError`. Без
  `open_api_spex` модуль — только дамп, и `schema:` не требуется.

  Переход: свой презентер события
  (`fields = event |> OutCodec.dump() |> Es.Event.Codec.to_fields()` и сборка
  `%{id, aggregateId, type, payload: Keys.camelize(...), at, by}`) → модуль с `use Core.Web.Event` и
  `Response.page_data(page, &Event.to_wire(&1, refs))`; словарь ссылок собирает usecase страницы
  событий (`Core.Labels.Refs.get/2`, без резолверов — пустой без запросов). Автор строкой id → модуль
  без `user_ref:`; автор ссылкой `{id, login}` → `user_ref: [dump:]`, у типа id автора —
  `use Core.Labels.ID, kind: :user, resolver:`; функция `dump:` получает имя `nil`, если у записи
  его нет. Своё правило у отдельного
  события — правкой результата: `%{Event.to_wire(event, refs) | payload: nil}`. Свой дамп сведений
  в презентере события (`dump_detail/2` над `Details.build/1` и
  `Map.merge(машинные_поля, %{title, details})`) → `labels: true` у того же модуля. Своя схема
  события и страницы событий → `user_ref: [dump:, schema:]` у того же модуля и
  `Response.Schema.page(MyAppWeb.Schemas.Event)` в `operation/2`; своя схема сведений с модулями
  видов и отдельная схема ссылки на запись `{entity, id, name}` удаляются.

  Переход ломает wire клиента страницы событий — сверить с клиентом до выката:
  - событие получает обязательное поле `version` — версию агрегата после события;
  - строки-id учётных записей в `payload` больше не подменяются ссылками, и опции для подмены нет:
    имена — в сведениях события (ADR-0066, «Решение»);
  - из OpenAPI-документа уходят свои компоненты страницы событий (`EventPage`) и ссылки на запись
    (`EntityRef`): страница — анонимная `Response.Schema.page/1`, ссылка на запись — внутри
    `<Имя>DetailRef`;
  - схемы видов сведений называются `<Имя>Detail<Вид>` (`EventDetailText`, …): своё название другой
    формы в OpenAPI-документе меняется. JSON `title` / `details` не меняется.

  В `app/15-web-api.md` — новый
  раздел «Событие страницы событий»: событие уходит на wire только через модуль с
  `use Core.Web.Event`, свой презентер события, своя схема события и страницы событий — MUST NOT; в
  разделе «Сведения событий» — сведения уходят на wire только через тот же модуль с `labels: true`,
  свой обход сведений в презентере и своя схема сведений — MUST NOT; в «Presenters» строка событий —
  `to_wire/2` модуля с `use Core.Web.Event` вместо `OutCodec.dump(event)`; в `app/00-index.md` —
  строка устаревшей формы.

- **OpenAPI-схема обёртки ответа `Core.Web.Response.Schema`** (решение —
  `docs/adr/0065-response-wrapper-schema-functions.md`; норма — `docs/rules/10-architecture.md`,
  «OpenAPI-схемы wire»). Раньше схему обёртки приложение описывало руками, и смена обёртки (ADR-0062)
  молча оставила её в старой форме. Теперь схему того, что пишет `Core.Web.Response`, даёт
  библиотека, и тест сверяет с ней `Response.success/0,1`, страницу `page_data/2` под `success/1`,
  `Response.error/2,3` и каждую строку `Core.Web.ErrorMapper.map/2`.
  `open_api_spex` теперь — `optional: true` зависимость библиотеки (ADR-0064).
  Модуль собирается, только если `open_api_spex` был у приложения при сборке `core`: добавленный
  позже требует `mix deps.compile core --force`. `Response.Schema.error()` — модуль
  `Core.Web.Response.Schema.Error` с названием `ErrorResponse`, одна схема на все статусы ошибки:
  `status` — `enum ["error"]`, `code` — строка без перечисления, `message`, открытый `data` с
  необязательным составом множества ошибок `errors: [{code, message}]`; пример — доменная ошибка с
  `data.errors`. Свой компонент ошибки → `Response.Schema.error()` (`alias Core.Web.Response`: лист
  `Schema` занят `OpenApiSpex.Schema`), свой модуль удаляется: было
  `{"Ошибка", "application/json", MyAppWeb.Schemas.Error}` → стало
  `{"Ошибка", "application/json", Response.Schema.error()}`; пример своего компонента старой формы
  (`{code, messages, data}`) больше не проходит ратчет примеров (`app/15-web-api.md`, «Schemas»).
  `Response.Schema.success(data)` / `success()` / `page(item)` — анонимные схемы успеха и страницы,
  без названия и без опции `title:`: `{status: enum ["ok"], data}`, у `success()` `data` — объект
  без свойств, у `page(item)` — `{items: [item], total: integer ≥ 0}`; `data` / `item` — модуль
  схемы, `%OpenApiSpex.Schema{}` или `%OpenApiSpex.Reference{}`. Объекты открытые
  (`additionalProperties: false` нет): новое поле обёртки не ломает валидацию ответа у клиента.
  Своя схема обёртки переписывается по способу:
  - хелпер, отдающий анонимную `%Schema{}`: было `data_response(Order)` / `info_response()` /
    `page(Order)` → стало `Response.Schema.success(Order)` / `success()` / `page(Order)`; хелпер и
    модули страниц ресурсов удаляются;
  - хелпер с названием: было `of(Order, "OrderResponse")` / `empty("OkResponse")` /
    `of(page_of(Order, "OrderPage"), "OrderPageResponse")` → стало те же вызовы без названия
    (`success(Order)` / `success()` / `page(Order)`): названия ответов уходят из components,
    тип ответа генератор клиента называет сам;
  - модуль ответа на операцию поверх хелпера: было
    `{"Заказ", "application/json", MyAppWeb.Schemas.OrderResponse}` с `schema/0` над хелпером →
    стало `{"Заказ", "application/json", Response.Schema.success(Order)}` по месту в `operation/2`,
    модуль удаляется;
  - `allOf` над своим компонентом обёртки: было
    `%Schema{allOf: [MyAppWeb.Schemas.Envelope, %Schema{properties: %{data: Order}}]}` в модуле
    ответа → стало `Response.Schema.success(Order)` по месту, компонент обёртки и модули ответов
    удаляются.

  В `app/15-web-api.md`, «Schemas», — схема обёртки ответа, страницы и ошибки —
  `Core.Web.Response.Schema`, своя — MUST NOT (было: «собираются общими хелперами»); в «Раскладке»
  обёртка, страница и ошибка ушли из `MyAppWeb.Schemas.*`; в `app/00-index.md` — строка
  устаревшей формы.

### Изменения контракта макросов

- **`use Core.Web.Response, codes:` и `Core.Web.Response.Code` удалены** (ADR-0062). Код ответа
  теперь — код `%Error{}`, и словарь кодов ответа стал вторым источником кода рядом с каталогом
  `<Aggregate>.Errors`. Правка потребителя: модули `MyAppWeb.Response` и `MyAppWeb.Response.Code`
  удаляются, вызовы `MyAppWeb.Response.*` → `Core.Web.Response.*` (`alias Core.Web.Response`); свой
  код ответа — код ошибки в каталоге агрегата или своя клоза `map/1` маппера. `boundary_lint
  --consumer` больше не считает `Response` частью корня `MyAppWeb`. В `app/00-index.md` — строка
  устаревшей формы вместе с телом `{code, messages, data}`.
- **`use Core.Es.ValueChanged` занимает в модуле имя `@es_value_changed`**: по нему
  `use Core.Labels.Fields, change:` ниже берёт вид значения изменения из `type:`. Свой атрибут
  `@es_value_changed` в модуле нагрузки переименовывается.

## 0.13.2

### Новое

- **Читатель Kafka запрашивает метаданные только своего топика.** Раньше
  `Core.Mq.Kafka.Reader` запрашивал метаданные всего кластера — раз в `partitions_interval_ms`
  при проверке роста партиций и при первой подписке, когда число партиций ещё не в кеше клиента
  (`:brod_client.get_metadata_safe/2` и `:brod.get_partitions_count_safe/2` шлют `{all, [Topic]}`):
  на большом кластере процесс клиента `:brod` разбирал и кешировал ответ по всем топикам, а куча
  читателя раздувалась копией ответа; оба процесса почти простаивают, и мусор держится до
  следующей сборки — это видно в `Core.Workers.PromEx` как высокая память клиента и читателей. Теперь запрос идёт по одному топику с `allow_auto_topic_creation => false`; брокер
  учитывает флаг с metadata v4 (Kafka ≥ 1.0), на таком брокере отсутствующий топик не создаётся.
  Код потребителя не правится; брокер Kafka ниже 1.0 с `auto.create.topics.enable=true` не
  поддерживается.

## 0.13.1

### Новое

- **Ответ usecase дополняется запросом `Query` другого контекста** (решение —
  `docs/adr/0061-response-completed-by-other-context-query.md`; норма потребителя —
  `docs/rules/app/10-architecture.md`, «Usecases»; `docs/rules/app/13-repos.md`, «Read-модель»).
  Раньше `Query` другого контекста читался только шагом проверки или решения, и поле другого
  контекста для показа требовало копии своей проекцией в каждом контексте-читателе; копия открывала
  то же поле без проверки владельца, только ценой таблицы, проекции и контракта событий. Теперь
  usecase MAY дополнить ответ экспортированным `Query` — одним вызовом на ответ, пачкой по всем id,
  и не отдаёт View с недополненным полем; поле под правом пользователя в View `Query` владелец не
  кладёт. Join между контекстами по-прежнему MUST NOT; копия — когда по полю нужны фильтр или
  сортировка. Как править: было — таблица и проекция копии поля в контексте-читателе (или запись
  в `DEBT.md` о чтении `Query` для показа), стало — вызов `Query` владельца в usecase чтения:
  `with {:ok, view} <- @read_repo.get(id, version, context), do: Owner.Query.complete(view, context)`;
  копия снимается удалением проекции (`docs/rules/22-projections.md`, «Удаление»).

## 0.13.0

### Ломающие изменения контракта

- **Проверка «требуется `dump/2`» у `use Core.Codec.Plugin` — по каждому типу.** Раньше сборка
  требовала только наличие `dump/2` (и `load/3` при `loadable: true`); теперь тип из `types:` —
  и семейство `union:` для `load/3` — обязан быть покрыт спекой `fields:` или ручной клаузой, иначе
  `CompileError` со списком непокрытых: в смешанном плагине «функция есть» больше не значит «тип
  обслужен», а непокрытый тип падал `FunctionClauseError` на первом вызове фасада. Клаузой типа
  считается та, чей первый аргумент — `%Type{}` (у `load/3` — `Type`), переменная с guard
  `var in [...]` — для модулей списка, или не литерал типа (переменная, `%mod{}`). Как править:
  плагин, который упал, — добавить клаузу непокрытого типа или убрать его из `types:` (было —
  `FunctionClauseError` при исполнении, стало — ошибка сборки).

- **Колбэков `dump_payload/2` / `load_payload/3` у `Core.Es.Event.Codec` больше нет: нагрузку
  события кодек выводит сам, её нестандартную форму задаёт плагин её типа** (решение —
  `docs/adr/0060-event-payload-via-codec-plugin.md`; `docs/rules/11-domain.md`, «Нагрузка-сущность»;
  норма потребителя — `docs/rules/app/11-domain.md`, «Кодек: по полям или ручной»).
  Нагрузку-struct, которая не по полям, не `Es.ValueChanged` и не Prim, кодек передаёт фасаду целиком,
  как нагрузку-Prim: клаузы `codec.dump(payload)` / `codec.load(Payload, wire)` повторялись в кодеках
  событий шаблоном, а у формы нагрузки было два места — плагин типа и кодек событий. Конверт не
  меняется. Определение `dump_payload/2` или `load_payload/3` в модуле кодека — `CompileError` с
  подсказкой, куда перенести форму; ошибка останавливает сборку до вывода типов. Как править:
  - передача фасаду — удалить (было —
    `def dump_payload(%Event.Moved{payload: %Address{} = a}, codec), do: codec.dump(a)` и
    `def load_payload(Event.Moved, wire, codec), do: codec.load(Address, wire)`, стало — ничего);
  - клаузы нагрузки-Prim и `ValueChanged` — удалить; клаузы нагрузки, повторяющей поля, — удалить,
    а нагрузку объявить `use Core.Es.Event.Payload`;
  - нестандартная форма — ручной плагин типа нагрузки в `<Aggregate>.Codec` с теми же телами, плагин —
    в `plugins:` фасада (было — `def dump_payload(%Event.Opened{payload: p}, codec), do: …` и
    `def load_payload(Event.Opened, wire, codec), do: …`, стало — `use Core.Codec.Plugin,
    types: [Event.Opened.Payload]` с `dump(%Event.Opened.Payload{} = p, codec)` и
    `load(Event.Opened.Payload, wire, codec)`); `@spec` и `@impl true` у прежних клауз уходят вместе
    с ними.

- **Нагрузка-сущность события без плагина в фасаде — `CompileError` сборки фасада**
  (`Core.Codec.Facade.validate_es_payloads!/1`). Тип нагрузки-сущности каждого события кодеков
  событий из `plugins:` обязан быть в `__codec_types__` какого-то плагина того же фасада: иначе
  событие не записать и не прочитать, а ошибка всплывала бы `ArgumentError` при исполнении. Как
  править: объявить тип нагрузки в Codec-плагине (по полям или ручном) и добавить плагин в
  `plugins:` (было — `payload: Address` без плагина `Address`, `ArgumentError` на первом `dump`;
  стало — `use Core.Codec.Plugin, fields: [{Address, …}]` в `plugins:` фасада).

- **`@spec` у `dump/2` / `load/3` плагина с `fields:` — `CompileError`**
  (`docs/rules/20-agreements.md`, «Спецификации типов»). Спека ручной клаузы — контракт всей
  функции, включая выведенные: она сужала контракт для сгенерированных клауз, а сборка молчала —
  ловил только Dialyzer у вызывающего (`breaks the contract` на фасаде). Как править: удалить
  `@spec` у этих функций, `@doc` и `@impl true` остаются (было — `@spec dump(Order.Item.t(),
  module()) :: map()`, стало — без спеки; контракт задаёт `@callback`).

### Новое

- **Codec-плагин по полям** (`docs/rules/11-domain.md`, «Codec (Prim и Entity)»; решение —
  `docs/adr/0056-codec-plugin-by-fields.md`). Тип, чья wire-форма повторяет поля один к одному,
  объявляется спекой полей, и `dump/2` / `load/3` генерирует библиотека: ручной плагин на каждую
  сущность был объёмным шаблоном, а поле, добавленное в struct и забытое в плагине, молча не попадало
  в wire. Ключи спеки сверяются с полями struct (без `__struct__` и `events`) — расхождение в любую
  сторону ловит сборка. Поле — ровно один вид: `prim:` (любой Prim, включая композит, кастомный
  kind и sensitive), `enum:` (атом как есть, загрузка `cast` / `cast_optional`), `entity:` (вложенный
  struct через фасад), `union: Family` (вариант семейства: дамп `codec.dump/1` в форме адреса,
  загрузка `codec.load(Family, raw)`; голова проверяет только `is_struct`, тип поля — `struct()`:
  варианты знает плагин семейства, а не родителя, — `docs/adr/0058-union-field-open-head.md`),
  `list:` (спека элемента, поэлементно; не список при загрузке —
  `%Error{ns: :codec, code: :invalid_value}`), `type:` (скаляр `Core.View` или `:map`, как есть);
  плюс `optional: true`, `wire: "ключ"` (по умолчанию имя поля строкой) и `default:` — wire-литерал
  вместо отсутствующего ключа или `nil` при загрузке: так строка jsonb, записанная до появления
  поля, читается без ручного плагина. Загрузка собирает struct литералом, первая ошибка поля —
  итог, лишние ключи wire игнорируются; голова сгенерированного `dump/2` закрывает struct и вид
  каждого поля. Многотиповый плагин смешивает типы по полям и ручные клаузы нетривиальных типов;
  ручная клауза на тип из `fields:` (литералом или guard `when mod in [...]`) — `CompileError`
  «never match», чтобы у типа был один источник wire; `@spec` у `dump/2` / `load/3` такого плагина —
  `CompileError` (пункт о `@spec` выше). `loadable: false` генерирует только `dump/2`; варианты
  семейства `union:` — `variants:` (пункт ниже). Тип объявляется ровно одной из опций: `types:`
  теперь перечисляет только ручные типы и необязателен (ADR-0057) — типы спеки в нём не
  повторяются, повтор — `CompileError`.

  Как править приложение (было → стало): плагин с ручными `dump/2` и `load/3`, повторяющими поля, →

  ```elixir
  use Core.Codec.Plugin,
    fields: [{Item, id: [prim: Item.ID], name: [prim: Item.Name], note: [prim: Item.Note, optional: true]}]
  ```

  без ручных клауз и без `types: [Item]`; ручные типы смешанного плагина остаются в `types:`.

  Дамп плагина по полям — map со **строковыми** ключами (`"id" => …`), как конверт события; ручной
  плагин с атомарными ключами (`%{id: …}`) после перевода меняет форму дампа, а вызывающий, который
  читал его по атому, падает `KeyError` при исполнении — сборка этого не видит. SHOULD — ключи-строки
  и у ручных плагинов (`docs/rules/11-domain.md`, «Codec (Prim и Entity)»): у смешанного плагина
  иначе две формы дампа в одном фасаде. Как править вызывающих (было → стало):
  - `Schema.to_model/1`: `%{id: dumped.id, code: dumped.code}` → `%{id: dumped["id"], code:
    dumped["code"]}` (`docs/rules/13-repos.md`, «Schema»);
  - проекции и прочее чтение дампа: `dumped.code` → `dumped["code"]`;
  - дамп, вставляемый в таблицу (`insert_all`) как есть, — собрать строку по колонкам из
    `dumped["…"]`: Ecto ждёт атомы колонок;
  - доклейка ключа к дампу: `Map.put(dumped, :id, …)` → `Map.put(dumped, "id", …)`, иначе в одной
    map атомарные и строковые ключи;
  - ручные клаузы соседних типов смешанного плагина и тесты кодеков (`dumped.supplier`) — на
    строковые ключи;
  - дамп `Core.Outbox.Record` через фасад (`InCodec.dump(record)`): `Core.Outbox.Codec` объявлен по
    полям, `dumped.topic` → `dumped["topic"]`; запись outbox в БД не меняется.

- **Варианты семейства — `use Core.Codec.Plugin, union: Family, variants: [...]`**
  (`docs/rules/11-domain.md`, «Варианты семейства (`variants:`)»; решение —
  `docs/adr/0057-union-variants-by-address.md`). Вариант объявляется адресом и спекой полей:
  `"tag"` — тегированная форма `%{"type" => "tag", "fields" => поля}`, `{"tag", key: value}` — она
  же с дискриминатором внутри `fields` (один тег у нескольких вариантов), `[key: value]` —
  дискриминатор среди полей без обёртки. Раньше разбор тега, таблицу тег ↔ модуль, `type/1` /
  `types/0`, выбор варианта и ошибки разбора каждый плагин писал руками, а `load(Variant, wire)`
  у части потребителей ждал голые поля, хотя `dump` отдавал тегированную форму. Генерируются
  `dump/2` варианта в форме адреса, симметричный `load(Variant, wire)`, `load(Family, wire)` на
  любой term, `type/1`, `types/0` и `__codec_variants__/0`; ошибки разбора — `ns: :codec`:
  `:invalid_value` (повреждённая форма) и `:unknown_tag` (`detail: %{tag:, discriminator:}`).
  Вариант, чьи поля расходятся с wire, — `{Type, адрес}`: поля пишут колбэки `dump_variant/2` /
  `load_variant/3`, адрес и выбор — библиотека. Ключи тегированной формы общие с
  `Core.Codec.Redump` (`{:tagged, _}`).

  Как править приложение (было → стало): ручные `dump(%Variant{})` →
  `%{"type" => tag, "fields" => …}`, `load(Family, wire)` с разбором тега, `load(Variant, поля)`,
  свои `type/1` / `types/0` и коды ошибок разбора →

  ```elixir
  use Core.Codec.Plugin,
    union: Shape,
    variants: [
      {Shape.Circle, "circle", radius: [type: :pos_integer]},
      {Shape.Rect, {"polygon", kind: :rect}, width: [type: :pos_integer], height: [type: :pos_integer]}
    ]
  ```

  и удалить ручные клаузы, `type/1` / `types/0` и коды ошибок разбора из каталога. Вызывающий
  `load(Variant, голые поля)` передаёт тегированную форму или грузит по семейству; поле struct
  дискриминатора (`kind: :rect`) остаётся в struct, из спеки уходит. Wire не меняется: адрес и
  дискриминатор пишутся как объявлены.

- **Нагрузка события по полям — `use Core.Es.Event.Payload, fields: [...]`**
  (`docs/rules/11-domain.md`, «Нагрузка по полям»; ADR-0056). Одна декларация даёт struct
  (`@enforce_keys` — все поля, кроме `optional:`), `@type t` по видам полей и позиционный `new/N` в
  порядке объявления, чья голова закрывает вид каждого поля; клаузы `dump_payload/2` /
  `load_payload/3` выводит `Event.Codec`. Раньше нагрузка требовала ручного модуля `Payload` с
  тривиальным `new` и пары клауз в кодеке, повторяющих поля. Спека — та же, что у плагина по полям,
  без `default:` (`CompileError`: событие развивается новым тегом и апкастом). Конверт не меняется,
  в фасаде нагрузка не регистрируется.

  Как править приложение (было → стало): `defstruct` + `new` в `Payload` и клаузы
  `dump_payload(%Event.X{} ...)` / `load_payload(Event.X, ...)`, повторяющие поля, →

  ```elixir
  defmodule Payload do
    use Core.Es.Event.Payload, fields: [name: [prim: Agg.Name]]
  end
  ```

  и удалить клаузы этого события из кодека; вызовы `Event.X.draft(Event.X.Payload.new(...))` не
  меняются.

- **Спека пере-дампа выводится из спеки полей** (`docs/rules/13-repos.md`, «jsonb-нагрузка на
  read-пути»; `docs/rules/11-domain.md`, «Плагин по полям (`fields:`)», «Варианты семейства
  (`variants:`)»; решение — `docs/adr/0059-derived-redump-spec.md`). Спеку `Core.Codec.Redump` типа
  из `fields:`, варианта из `variants:` и семейства с `variants:` генерирует плагин: ручная спека
  повторяла Prim полей, уже объявленные спекой кодека, а расхождение с ним ловил только сверочный
  тест. Тип по полям — `{:map, %{wire-ключ => спека}}`: приводимый Prim (и plain-kind) —
  `{:prim, P}`, `entity:` / `union:` — `{:codec, M}`, `list:` — `{:list, _}`, sensitive —
  `:sensitive`; кастомный kind, `enum:` и `type:` не входят. Вариант — форма его дампа
  (тегированный — `{:tagged, %{тег => {:map, поля}}}`, без обёртки — `{:map, поля}`); семейство
  сливает спеки вариантов одного тега (формы без обёртки — всех), одноимённый ключ с разной спекой —
  `CompileError`. Ручной плагин объявляет спеку колбэком `redump_spec/1`.

  Узлы `Core.Codec.Redump`: `{:codec, Type}` — спеку типа отдаёт фасад, переданный в `run/3`, при
  исполнении (тип плагина без спеки — `ArgumentError` с именами типа и плагина, модуль без
  плагина — с именами типа и фасада); `:sensitive` — значение поля `{:map, _}`, ключ удаляется из результата. `validate!/1`
  принимает оба, прежние ручные спеки проходят без изменений. `Core.View`: `jsonb: Type` и
  `list: [jsonb: Type]` — пере-дамп по `{:codec, Type}`, тип `map()` / `[map()]`; Prim, `Core.Enum`
  и не собранный модуль — `CompileError`; `jsonb: {Mod, :fun}` не меняется.

  Как править приложение (было → стало): ручная спека типа по полям или семейства с `variants:` и
  ссылка `jsonb: {Order.Line.Codec, :snapshot_redump_spec}` → `jsonb: Order.Line`, функция спеки
  удаляется; `def snapshot_redump_spec` ручного плагина → `@impl true def redump_spec(Order.Snapshot)`
  с той же спекой и `jsonb: Order.Snapshot`; вызов спеки чужого плагина внутри ручной
  (`Other.Codec.item_redump_spec()`) → `{:codec, Other.Item}`. Сверочный тест read-wire для формы,
  целиком выведенной плагином, можно удалить; для формы с ручной частью он остаётся.

- **Норма потребителя: тип один к одному с wire — по полям** (`docs/rules/app/11-domain.md`, «Кодек:
  по полям или ручной»; `docs/rules/19-testing.md`, «Codec: round-trip»; ADR-0056). SHOULD: сущность,
  агрегат и нагрузка события, чья wire-форма совпадает с полями (с точностью до `wire:`), объявляются
  `fields:` / `Core.Es.Event.Payload`; ручной плагин — для расхождения сильнее переименования ключа
  (словарь, вычисляемое поле, инвариант на загрузке); нагрузка-value object — ручными
  клаузами кодека события одной строкой через фасад, а не повтором её полей спекой. Round-trip и
  golden-фикстуры обязательны и для типов по полям: round-trip проверяет объявление автора, а
  переименование поля молча меняет wire события. Норма — SHOULD, существующий код сборку не валит.

  Как править приложение (было → стало): ручные `dump/2` / `load/3` или `dump_payload/2` /
  `load_payload/3`, повторяющие поля, → спека `fields:` или `use Core.Es.Event.Payload` (примеры —
  пункты выше); round-trip-тест и golden-фикстуры при переводе остаются как были.

  Семейство union, чей вариант узнаётся по адресу в данных, SHOULD объявляться `variants:` (ручной
  разбор тега → `variants:`, пример — пункт о вариантах выше); `load(Variant, wire)` MUST принимать
  ту же форму, что отдаёт `dump(variant)` (было — `load(Variant, поля)` при тегированном `dump`,
  стало — `load(Variant, тегированная форма)`; сгенерированная загрузка так и устроена).

  Поле, которое хранит вариант семейства, SHOULD объявляться видом `union: Family` (ADR-0058):
  ручная обёртка над `codec.load(Family, raw)` держала ручным весь тип, остальные поля которого
  повторяют wire. Как править (было → стало): ручные `dump/2` / `load/3` или `dump_payload/2` /
  `load_payload/3` с `dump_optional(discount, codec)` / `load_optional(Order.Discount, …)` →
  `discount: [union: Order.Discount, optional: true]` в спеке полей; свой код ошибки обёртки для
  повреждённой формы уходит — загрузка семейства отвечает `:invalid_value` / `:unknown_tag`.

  Спеку пере-дампа jsonb типа по полям, варианта и семейства с `variants:` выводит плагин: ручная
  спека такого типа — MUST NOT, ручной плагин объявляет спеку колбэком `redump_spec/1`, на спеку
  чужого типа ссылаются `{:codec, Type}`; jsonb-поле View — `jsonb: Type`, если у формы есть тип
  (`docs/rules/app/11-domain.md`, «Кодек: по полям или ручной»; `docs/rules/app/13-repos.md`,
  «View»). Сверка read-wire обязательна только для формы с ручной частью (`docs/rules/19-testing.md`,
  «jsonb на read-пути: контракт wire»). Как править (было → стало): ручная спека типа по полям и
  `jsonb: {Mod, :fun}` на неё → `jsonb: Type`; `<форма>_redump_spec/0` ручного плагина →
  `redump_spec/1`; вызов функции спеки чужого плагина → `{:codec, M}`.

  jsonb-поле View без форматируемых Prim (`:uuid` / `:datetime` / `:date` / `:decimal`) на любой
  глубине MAY объявляться `type: :map`, функция с пустой спекой ради него — SHOULD NOT
  (`docs/rules/13-repos.md`, «jsonb-нагрузка на read-пути»; `docs/rules/app/13-repos.md`, «View»),
  форма с ними — по-прежнему `jsonb:`; сверка read-wire к такому полю не применяется. Как править (было → стало):
  `attrs: [jsonb: {Mod, :attrs_spec}]` с `def attrs_spec, do: {:map, %{}}` → `attrs: [type: :map]`,
  функция спеки удаляется.

- **`type: :map` у `Core.View`** (`docs/rules/13-repos.md`, «View (read-модель)», «jsonb-нагрузка
  на read-пути»). jsonb, которую переводить не нужно, — словарь строк, свободная map — объявлялась
  только `jsonb: {Mod, :fun}` с пустой спекой `{:map, %{}}`, и функция спеки существовала лишь ради
  View. Теперь `type: :map` — в `fields:`, `forms:` и элементом `list:`: значение уходит в дамп как
  есть, тип поля — `map()` (`map() | nil` при `optional: true`, `[map()]` элементом списка). Состав
  формы сборка не проверяет: форматируемый Prim внутри `type: :map` уйдёт во внутреннем профиле.
  Неизвестный `type:` — по-прежнему `CompileError`, `:map` — в перечне допустимых. Как править —
  пункт о норме выше.

### Изменения контракта макросов

- **`use Core.Codec.Plugin, fields: [{Type, spec}]`** — необязательная опция плагина по полям.
  Повтор типа или тип, названный ещё и в `types:` / `variants:`, — `CompileError`; ошибка спеки
  (не Prim в `prim:`, не `Core.Enum` в `enum:`, не struct в `entity:`, в `union:` — не модуль,
  struct или `Core.Enum` с подсказкой `entity:` / `prim:` / `enum:`, неизвестный `type:`,
  `optional:` внутри `list:`, `default:` с `optional: true` или при `loadable: false`, `default:`
  у `enum:` вне значений enum, неизвестный ключ, расхождение со struct) — `CompileError` с именем
  плагина, типа и поля. Тип из `fields:` делает ручные `dump/2` / `load/3` необязательными.
- **`types:` у `use Core.Codec.Plugin` — только ручные типы, необязателен.** Типы плагина
  (`__codec_types__/0`) — объединение `types:`, ключей `fields:` и модулей `variants:`; плагин без
  типов — `CompileError` (было — `types:` обязателен и перечисляет все типы, стало — только ручные).
- **`use Core.Codec.Plugin, variants: [...]`** — варианты семейства; требует `union:`. Проверки
  сборки (`CompileError` с именем плагина и варианта): две формы адреса в плагине, повтор адреса,
  общий тег без дискриминатора у каждого варианта, разные ключи дискриминатора у одного тега,
  wire-ключ поля, равный ключу дискриминатора, значение по умолчанию поля дискриминатора, не равное
  объявленному; ручной вариант без клаузы `dump_variant/2` / `load_variant/3`; ручная клауза
  `dump/2` / `load/3` на вариант или семейство — «never match»; `@spec` у `dump/2` / `load/3` —
  как у `fields:`. Новые optional `@callback` `Core.Codec.Plugin`: `dump_variant/2`,
  `load_variant/3`. Плагин с `variants:` занимает имена `type/1`, `types/0`, `__codec_variants__/0`
  и приватную `__codec_variant__/3`.
- **`__codec_redump__/1` у плагина и фасада, колбэк `redump_spec/1`.** `use Core.Codec.Plugin`
  генерирует `__codec_redump__/1` (`@doc false`) на каждый свой тип и семейство со спекой и
  `__codec_redump_missing__/0` — типы без неё; оба имени заняты. Плагин без спек (кодек событий,
  `View.Codec`, ручной без `redump_spec/1`) `__codec_redump__/1` не имеет: отказ по типу без спеки
  бросает фасад, и у Dialyzer нет `invalid_contract` на плагине и «will not succeed» на фасаде.
  Новый optional `@callback redump_spec(module()) :: Core.Codec.Redump.spec()` `Core.Codec.Plugin`:
  клаузы — на ручные типы, ручные варианты (спека их полей) и семейство `union:` без `variants:`;
  клауза на тип с выведенной спекой — `CompileError` «never match». `use Core.Codec.Facade`
  генерирует `__codec_redump__/1`, `Core.Codec.Facade.Behaviour` получает
  `@callback __codec_redump__(module()) :: Core.Codec.Redump.spec()`: контракт «`dump/1`, `load/2`,
  `load!/2` — и больше ничего» уточнён до «никаких функций данных».
- **`use Core.Es.Event.Codec` выводит клаузы нагрузки любого события.** Нагрузка
  `use Core.Es.Event.Payload` и `use Core.Es.ValueChanged` — по её спеке, Prim и сущность — передачей
  фасаду целиком (было — ручные клаузы обязательны, стало — не пишутся; ручные — «Ломающие изменения
  контракта»). Конверт не меняется: Prim — голое значение `codec.dump(p)`, сущность — дамп плагина её
  типа, `ValueChanged` — `%{"old_value" => …, "new_value" => …}` по виду `type:` (Prim, `Core.Enum` —
  атом, сущность), `nil` при `nilable: true`. Макрос занимает в кодеке ещё атрибуты `@es_derived` и
  `@es_payloadless`.
- **`use Core.Es.ValueChanged` принимает enum-тип и отдаёт свою спеку.** `type:` — Prim, `Core.Enum`
  или struct сущности (раньше enum-тип не собирался: голова `new/2` требовала `%Type{}`); голова
  `new/2` у enum — атом. `__es_value_changed__/0` отдаёт `[type: …, nilable: …]` — по нему кодек
  событий строит спеку нагрузки.

## 0.12.0

### Ломающие изменения контракта

- **Создание и upsert event-sourced агрегата отдают представление, как команда**
  (`docs/rules/app/10-architecture.md`, «Usecases»; `docs/rules/22-projections.md`,
  «Read-after-write»; `docs/rules/app/15-web-api.md`, «Ожидание проекции»; решение —
  `docs/adr/0055-create-and-upsert-respond-view.md`, заменяет ADR-0027 в ответе создания на 200).
  Создание отдавало `{id, version}` и при `:projected`: доводы ADR-0027 и ADR-0039 относились к
  любой команде, а клиент после каждого создания читал представление вторым запросом. Теперь
  создание и upsert при `:projected` отдают представление, прочитанное запросом актора; `{id,
  version}` на 200 и на 202 осталось у удаления — операции, после которой запрос актора объект не
  отдаёт: проекция удаляет строку или оставляет её, и форма ответа от этого не зависит. Операция,
  после которой объект читается (архивирование, деактивация), — команда.

  Как править приложение (было → стало):
  - usecase создания и upsert `:: {:ok, {:projected | :accepted, ID.t(), Version.t()}}` →
    `:: {:ok, {:projected, View.t()}} | {:ok, {:accepted, ID.t(), Version.t()}}`; ветка
    `:projected` — `projected(id, version, context)` из хелпера ожидания, как у команды
    (`docs/rules/22-projections.md`, «Read-after-write»);
  - экшен создания `MyAppWeb.Accepted.written(conn, result)` →
    `MyAppWeb.Accepted.respond(conn, result, render)`; операция создания объявляет в `ok:` схему
    представления вместо `MyAppWeb.Schemas.Written`, `accepted:` — без изменений;
  - удаление — без изменений; архивирование с формой удаления, после которого объект читается, →
    исходы команды и `respond/3`;
  - тесты, которые сопоставляли `{:ok, {:projected, ^id, version}}` создания, →
    `{:ok, {:projected, view}}`.

## 0.11.0

### Ломающие изменения контракта

- **Раскладка контекста — вертикаль по агрегату, контекст — граница Boundary**
  (`docs/rules/app/10-architecture.md`, «Состав контекста», «Модуль-оглавление», «Направления
  зависимостей», «Boundary», «Usecases»; `docs/rules/app/11-domain.md`, «Фасады и реестр плагинов»,
  «Prim и Enum»; `docs/rules/app/12-errors.md`; `docs/rules/app/13-repos.md`, «Read-модель»,
  «Репозитории актора»; решение — `docs/adr/0037-vertical-layout-context-boundary.md`, заменяет
  ADR-0023 и пункты ADR-0025 о циклах, типе модели в `Common` и корне контекста; запись и чтение
  между контекстами — `docs/adr/0038-one-context-per-transaction.md`; стартовая инициализация
  нескольких контекстов — `docs/adr/0048-bootstrap-session-lock.md`; общая модель нескольких
  агрегатов — `docs/adr/0049-concept-catalog.md`). `Common` и срезы
  инициаторов разносили агрегат, его чтение и его usecases по разным деревьям: чтение копировалось в
  срезах, а направления между контекстами держали правила линтера и ревью. Теперь всё об агрегате —
  в его каталоге, usecases — модулем на актора в подкаталоге актора, а то, что не принадлежит одному
  агрегату, — в каталогах уровня контекста по виду (`values/`, `errors.ex`, read-модель по
  назначению, `reactions/`). Каждый контекст — граница Boundary верхнего уровня: ссылку мимо его
  `exports` и цикл между контекстами ловит сборка; цикл, который пока не развязать, — `dirty_xrefs`
  и строка `DEBT.md`. Одна транзакция пишет один контекст, а таблицы read-модели другого контекста
  не читаются join: такие связи сборка не видит, и граница держалась бы ревью. Плагины кодека
  объявляет контекст, и новый кодек не правит центральный список.

  `boundary_lint --consumer`: правила `common-slice`, `foreign-slice`, `sibling-slice` и
  `subsystem-slice` удалены — направления держит Boundary. `bc-root` ловит `<BC>.Common` и срез на
  уровне контекста — одно нарушение на часть; `projection-layout` ждёт
  `<BC>.<ReadModel>.Projection`; `module-path` проверяет события и команды семейства на глубине
  каталога агрегата; `bc-index` требует `use Boundary` в оглавлении. Режима старой раскладки нет.

  Как править приложение (было → стало):
  - `MyApp.Domain.<BC>.Common.<Aggregate>…` в `<bc>/common/<aggregate>/` →
    `MyApp.Domain.<BC>.<Aggregate>…` в `<bc>/<aggregate>/`;
  - usecases среза `MyApp.Domain.<BC>.<Actor>.Usecases.<Aggregate>` →
    `MyApp.Domain.<BC>.<Aggregate>.<Actor>.Usecases` в `<bc>/<aggregate>/<actor>/usecases.ex`;
    чтение, общее нескольким акторам, — `<Aggregate>.Usecases`, у read-модели по назначению —
    `<ReadModel>.<Actor>.Usecases` и `<ReadModel>.Usecases`; операция над равноправными
    агрегатами `<Actor>.Usecases.<Usecase>` → `<BC>.<Operation>.<Actor>.Usecases` в
    `<bc>/<operation>/<actor>/usecases.ex`; хелпер `<Actor>.Usecases.<Aggregate>.Query` →
    `<Aggregate>.Query` в каталоге агрегата;
  - actor-репозитории среза `<BC>.<Actor>.<Aggregate>.{Repo,ReadRepo}` и View среза →
    `<Aggregate>.<Actor>.{Repo,ReadRepo,View}` в подкаталоге актора; ACL-фильтр — `default/1` в
    `Specs` актора; ключи кеша `.Cached` — под новым именем ReadRepo;
  - значение без владельца `<BC>.Common.<Value>` → `<BC>.Values.<Value>`; read-модель `Common` не по
    агрегату → каталог по назначению `<BC>.<ReadModel>`; тип модели контекста — в каталог
    агрегата-владельца или в `values/`; модель нескольких агрегатов, которая не значение и не
    read-модель (правила и шаблоны расчёта, их реестр, кодеки и ошибки), → каталог понятия
    `<BC>.<Concept>`, имя понятия — не `Process`; тип в каталоге агрегата, чьё имя совпало с актором,
    → переименовать тип, кроме учётной записи, от имени которой действует актор
    (`Users.User.System` рядом с `Users.User.System.Usecases` остаётся); адаптер канала, которому нужны данные другого контекста, → остаётся в
    контексте и берёт их через `exports` владельца, его сетевой транспорт — подсистема без чтения
    контекстов; каталог ошибок нескольких владельцев `<BC>.Common.Errors` → `<BC>.Errors` в
    `<bc>/errors.ex`; аксессор `<BC>.Common.CurrentUser` → `<BC>.<Aggregate>.CurrentUser` в каталоге
    агрегата учётной записи; значения, аксессор и каталог ошибок, на которые ссылаются другие
    границы, — в `exports` контекста;
  - список `MyApp.Codec.plugins/0` с плагинами всех контекстов → оглавление контекста объявляет
    `codec_plugins/0`, `MyApp.Codec.plugins/0` склеивает их и добавляет `Core.Outbox.Codec`;
  - usecase, который пишет второй контекст через его `Common` (репозиторий, агрегат), → вторая
    запись — задача второго контекста, поставленная в той же транзакции его экспортированной
    функцией, или его реакция на событие; нужна атомарная запись двух контекстов — контексты
    склеиваются; стартовая инициализация под одной `advisory_xact!` на два контекста → usecases
    каждого контекста своими транзакциями внутри `Core.Helper.Lock.with_advisory!/4`, шаги
    идемпотентны;
  - join ReadRepo на таблицы read-модели `Common` чужого контекста → нужные поля копирует своя
    проекция из экспортированных событий другого контекста; join — только внутри своего контекста;
  - оглавление `MyApp.Domain.<BC>` без кода → корень границы: `use Boundary` с `deps` (контексты,
    от которых зависит, `MyApp.Codec`, модули приложения, которые он зовёт) и `exports` (модули
    usecases, View, типы ID, события, плагины кодека);
  - граница `MyApp` на весь домен → её нет; `MyApp.Codec` — граница с `check: [out: false]`;
    `MyApp.DAO` и `MyApp.StreamID` → `MyApp.Infra.DAO` и `MyApp.Infra.StreamID` границы-стока
    `MyApp.Infra` (`config :core, dao:`, `config :my_app, MyApp.Infra.DAO` и `ecto_repos:` — вместе
    с ним); каждый модуль `lib/` принадлежит границе. Префикс telemetry репозитория Ecto выводится
    из имени модуля и становится `[:my_app, :infra, :dao]`: прежние имена событий сохраняет
    `telemetry_prefix: [:my_app, :dao]` в конфигурации репозитория, иначе правятся обработчики и
    `OpentelemetryEcto.setup/2`; метка `repo` метрик (`…_es_projection_signal_*`) становится
    `MyApp.Infra.DAO` — дашборды и алерты по ней правятся. Существующие миграции
    `MyApp.DAO.Migrations.*` не переименовываются: каталог `priv/dao/migrations` прежний;
  - `MyAppWeb` с `deps: [MyApp]` → `deps` — контексты и `MyApp.Codec`, без `MyApp.Infra`;
  - `MyApp.Application` и `MyApp.PromEx` с `top_level?: true` и `deps: [MyApp, …]`, mix-таски
    `classify_to: MyApp` → граница корня `MyAppApp` (пункт «Корень приложения — граница
    `MyAppApp`…» ниже);
  - взаимные ссылки контекстов (`SHOULD NOT`) → цикл — ошибка сборки, отступление — `dirty_xrefs`
    на одной стороне и строка `DEBT.md`;
  - маркеры `boundary-lint: allow` правил `common-slice`, `foreign-slice`, `sibling-slice`,
    `subsystem-slice` и их строки `DEBT.md` удаляются.

- **Корень приложения — граница `MyAppApp`, контекст объявляет проекции, процессы и детей**
  (`docs/rules/app/10-architecture.md`, «Top-level namespaces», «Корень и сток», «Состав
  контекста», «Модуль-оглавление», «Направления зависимостей», «Boundary»;
  `docs/rules/app/11-domain.md`, «Context»; `docs/rules/app/17-otp-concurrency.md`, «Дерево
  процессов», «Объявления контекста», «Проекции и процессы агрегата», «Фоновые задания»,
  «Наблюдение за процессами»; `docs/rules/app/19-testing.md`; `docs/rules/app/20-agreements.md`;
  пометка в `docs/adr/0024-component-owns-its-subtree.md`; фабрика контекста —
  `docs/adr/0044-context-factory-boundary.md`). Модули, которые собирают приложение целиком, —
  `Application`, `PromEx`, дерево очереди, сервер метрик, задачи релиза — были модулями верхнего
  уровня `MyApp.*`, а `Application` и `PromEx` — соседними границами, которые не могли ссылаться
  друг на друга; без границы `MyApp` остальные оказались бы вне границ. Списки проекций, процессов и
  наблюдаемых процессов были центральными: новая проекция правила `MyApp.Projections`, новый
  компонент — `Application` и провайдер `watch_list`. Теперь корень — одна граница `MyAppApp`, и
  `watch_list/0` приложения живёт в `Application` рядом с детьми, которых наблюдает. Контекст сам
  объявляет свои проекции, процессы агрегатов, корни компонентов и их списки для метрик модулем
  `<BC>.Supervision`, а корень склеивает их по списку контекстов. Объявления лежат не в
  оглавлении: от оглавления фасад кодека зависит на компиляции, и ссылки на проекции и компоненты,
  которые зовут фасад, замкнули бы цикл — правка любого модуля контекста пересобирала бы фасад.
  Архитектурный тест «web не ссылается на `*Repo` и `DAO`» заменён сборкой: `check: [aliases: true]`
  у `MyAppWeb` видит и модуль, переданный значением (`Transact.run(DAO, …)`). Обвязка тестов —
  граница `MyAppTest`: `boundary` относит модуль к границе по префиксу имени, и `MyApp.DataCase`
  без границы `MyApp` оказался бы вне границ. Фабрика контекста `MyApp.ContextFactory` тоже
  оказалась бы вне границ, а экспортом контекста учётной записи держала бы в нём обвязку всего
  приложения: теперь она — своя граница над границей аксессора текущего пользователя. Её зовут
  изнутри контекстов, и лежит она ниже всех вызывающих; граница аксессора от неё не зависит,
  иначе цикл.

  Как править приложение (было → стало):
  - `MyApp.Application`, `MyApp.PromEx`, `MyApp.MetricsServer`, `MyApp.Release` в `lib/my_app/` →
    `MyAppApp.Application`, `MyAppApp.PromEx`, `MyAppApp.MetricsServer`, `MyAppApp.Release` в
    `lib/my_app_app/`; `MyApp.Outbox` не переезжает, а уходит — пункт «Очередь outbox — готовое
    дерево `Core.Outbox.Supervisor`»; корень границы — модуль
    `MyAppApp` в `lib/my_app_app.ex`: `use Boundary` с `deps` (контексты, подсистемы,
    `MyApp.Infra`, `MyAppWeb`) и `contexts/0`;
  - границы `MyApp.Application` и `MyApp.PromEx` с `top_level?: true`, mix-таски
    `classify_to: MyApp` → одна граница `MyAppApp`, `use Boundary, classify_to: MyAppApp`;
  - `mod: {MyApp.Application, []}` в `mix.exs` → `mod: {MyAppApp.Application, []}`; команды
    `bin/my_app eval 'MyApp.Release.<fun>(…)'` в скриптах выката, образе и runbook →
    `bin/my_app eval 'MyAppApp.Release.<fun>(…)'`; имя `MyApp.Supervisor` корня дерева →
    `MyAppApp.Supervisor`;
  - новый модуль контекста `MyApp.Domain.<BC>.Supervision` в `lib/my_app/domain/<bc>/supervision.ex`
    с `projections/0`, `processes/0`, `children/0`, `watch_list/0`, а при плагинах `Core.Mq.PromEx`
    и `Core.Cache.PromEx` — `stream_readers/0`, `kafka_readers/0`, `caches/0` (имена Cachex, `[atom()]`);
    пустая часть — `[]`; контекст экспортирует `Supervision`, `MyAppApp.contexts/0` перечисляет
    такие модули в порядке зависимостей контекстов;
  - `MyApp.Projections.opts/0` со списком проекций → `MyAppApp.Application.projection_opts/0`
    склеивает `projections/0` объявлений; ключ `config :my_app, MyApp.Projections` в
    `config/runtime.exs` и `config/test.exs` → `config :my_app, Core.Es.Projection.Supervisor`;
    `projections:` плагина `Core.Es.PromEx` → `{MyAppApp.Application, :projection_opts, []}`;
  - `MyApp.Processes.list/0` и `opts/1` → `MyAppApp.Application.processes/0` склеивает
    `processes/0` объявлений, опции — `process_opts/1`; `processes:` плагина `Core.Es.PromEx` →
    `{MyAppApp.Application, :processes, []}`;
  - корни компонентов контекста детьми `Application` → `children/0` объявлений; `start/2` ставит их
    после разделяемой инфраструктуры, включая планировщик задач, в порядке `contexts/0`;
  - провайдер `MyApp.PromEx.Workers.watch_list/0` → `MyAppApp.Application.watch_list/0`, в нём —
    `watch_list/0` объявлений вместо корней компонентов контекстов; `watch:` плагина
    `Core.Workers.PromEx` → `{MyAppApp.Application, :watch_list, []}`; провайдеры читателей и
    размеров кешей `MyApp.PromEx.*` → `MyAppApp.PromEx.*`, части контекстов — из `stream_readers/0`,
    `kafka_readers/0` и `caches/0` объявлений;
  - архитектурный тест `MyApp.ArchitectureTest` и строка ратчета «web-слой не ссылается на `*Repo`
    и `DAO`» → удаляются; граница `MyAppWeb` → `check: [aliases: true]`;
  - `MyApp.ContextFactory` без своей границы → `use Boundary, deps: [<граница аксессора>]` в
    модуле фабрики: контекст учётной записи или `MyApp.Auth`; фабрика — в `deps` контекстов,
    `MyAppWeb`, `MyAppIngest` и корня; зависимость границы аксессора от фабрики (прямая или через
    её `deps`) → контекст воркеров и подписчиков этой границы собирается там
    `Core.Context.new/0`, `Core.Repo.Sc.init/1` и аксессором;
  - `MyApp.DataCase`, `MyAppWeb.ConnCase` и прочая обвязка `test/support/` под `MyApp.*`
    (контрактные наборы, дублёры) → `MyAppTest.DataCase`, `MyAppTest.ConnCase`, `MyAppTest.*`;
    корень границы — модуль `MyAppTest` в `test/support/` с
    `use Boundary, check: [in: false, out: false]`; заготовка `test/my_app_test.exs` от `mix new` →
    удалить: имя занято границей;
  - модули верхнего уровня вне таблицы границ → Ecto-типы схем — `MyApp.Infra.Types.<Type>` в
    стоке, настройка трассировки и сэмплер — `MyAppApp.Otel.*` в корне, прочее — подсистема
    `MyApp.<Subsystem>` со своей границей; модули telemetry компонентов, на которые ссылаются
    плагины PromEx корня, — в `exports` их контекста, а литерал имени события компонента в плагине
    корня → функция его модуля telemetry (`docs/rules/app/21-observability.md`, «Метрики»);
  - сервер метрик `MyAppApp.MetricsServer` в начале `children` → в конце, перед
    `MyAppWeb.Endpoint`: поднятый раньше компонентов, он отдавал `up=0` до их старта;
  - плаг аутентификации web, который кладёт пользователя аксессором в собранный контекст, →
    `MyApp.ContextFactory.with_user/2`;
  - исключение Credo `Refactor.IoPuts` для `lib/my_app/release.ex` и `lib/my_app/release/` →
    `lib/my_app_app/release.ex` и `lib/my_app_app/release/`;
  - компилятор `boundary` не во всех окружениях → `compilers: [:boundary] ++ Mix.compilers()` в
    `project/0`.

- **Проекцию ждёт usecase по `wait:`, web выбирает только статус**
  (`docs/rules/22-projections.md`, «Read-after-write»; `docs/rules/20-agreements.md`, «Разделение
  изменения и чтения (CQS)»; `docs/rules/app/10-architecture.md`, «Usecases», «Слои и зависимости»;
  `docs/rules/app/15-web-api.md`, «Ожидание проекции»; `docs/rules/app/19-testing.md`, «Event
  sourcing»; `docs/rules/19-testing.md`, «Ветка неготовой read-модели»; решение —
  `docs/adr/0039-usecase-awaits-projection-by-wait.md`, заменяет ADR-0030 в пунктах «usecase
  проекцию не ждёт» и «хелпер получает колбэк ожидания»; запрос с `wait:`, чтение без отставания и
  исходы без представления — `docs/adr/0047-query-awaits-projection.md`, запрос другого контекста
  в `Query` — `docs/adr/0053-query-for-other-contexts-without-declaration.md`; пустой пакет —
  `docs/adr/0051-batch-command-unchanged.md`). Ожидание проекции было делом экшена: литеральный
  захват `&Projection.await(Agg, id, &1)` повторялся в каждом контроллере, воркер и подписчик ждали
  своим кодом, а с границей Boundary на контекст проекция и ReadRepo в его `exports` не входят —
  экшен ждать и читать read-модель больше не может. Теперь изменяющий usecase event-sourced агрегата
  принимает `wait: :none | pos_integer()` и после commit, вне транзакции, сам ждёт проекцию
  литеральным `Projection.await/3` с ID, суженным до `%Agg.ID{}`, — сборка сверяет агрегат и ID, как
  прежде в экшене. Дождавшись, команда отдаёт представление, прочитанное запросом актора, создание,
  удаление и upsert — `{id, version}`; не дождавшись или не прочитав — `{id, version}` с тегом
  `:accepted`. Экспортированный запрос MAY принимать тот же `wait:` и ждать до чтения: так реакция
  другого контекста исполняет «дождаться проекции читаемой read-модели». Прежние ответы API, схемы
  `Written` и `Prefer`, заголовок `Preference-Applied` не меняются; новый — 204 пакетной команды с
  пустым пакетом, строкой таблицы `Prefer`.

  Как править приложение (было → стало):
  - команда event-sourced агрегата `take(id, version, context) :: {:ok, Version.t()}` →
    `take(id, version, context, opts \\ [])` с `wait: :none | pos_integer()`, по умолчанию `:none`,
    `:: {:ok, {:projected, View.t()}} | {:ok, {:accepted, ID.t(), Version.t()}}`; после записи —
    хелпер ожидания `awaited/2` в модуле usecases (`docs/rules/22-projections.md`,
    «Read-after-write»), `:projected` — чтение представления запросом `get` актора, отказ чтения —
    `:accepted`;
  - создание, удаление и upsert `{:ok, {ID.t(), Version.t()}}` / `{:ok, Version.t()}` →
    `{:ok, {:projected | :accepted, ID.t(), Version.t()}}`; команда агрегата без read-модели —
    `{:ok, {:accepted, ID.t(), Version.t()}}`, `wait:` она не принимает; пакетная команда с пустым
    пакетом (`{:ok, nil}`) → `{:ok, :unchanged}`, `MyAppWeb.Accepted.respond/3` отвечает на него 204
    без `Preference-Applied`, операция объявляет ответ 204;
  - правило реакции, которое ждёт проекцию другого контекста и читает его ReadRepo, → его
    `Query` с `wait:`, ошибка ожидания — `{:error, _}` и повтор; чтение учётной записи свёрткой
    потока через репозиторий другого контекста → его read-модель без таблицы и её
    `<ReadModel>.Query` (`docs/rules/app/13-repos.md`, «Read-модель»);
  - вызывающие, которые read-модель после записи не читают (воркер, подписчик, mix-таска), —
    `{:ok, version}` → `{:ok, {:accepted, _id, version}}`, `wait:` не передают; своё ожидание
    проекции у них → `wait:` usecase;
  - `MyAppWeb.Accepted.respond` / `written` с колбэком ожидания `&Projection.await(Agg, id, &1)`
    или результатом ожидания (любой арности, например
    `respond(conn, &Projection.await(Agg, id, &1), {id, version}, render)`) →
    `MyAppWeb.Accepted.respond(conn, result, render)`, где `result` — результат usecase, вызванного
    с `wait: MyAppWeb.Accepted.wait(conn)`, а `render` — `(conn, view -> conn)` вместо перечитывания
    read-модели; `written(conn, &Projection.await(Agg, id, &1), id, version)` →
    `written(conn, result)`; новая `wait/1` переводит `Core.Web.Prefer.mode/2` в `wait:`
    (`:respond_async` → `:none`, `{:wait, ms}` → `ms`);
  - `defp` экшена с захватом `&Projection.await(Agg, id, &1)` и сужением ID → удаляется: ожидание и
    сужение — в хелпере ожидания usecase;
  - тест ветки 202 в `MyAppTest.ConnCase` через `Core.Es.Projection.Test.with_rebuilding/2` → тест
    ветки `:accepted` usecase в `MyAppTest.DataCase, async: false`, один на модуль usecases с
    ожиданием; тест хелпера — `wait/1` в трёх ветках `Prefer`, `respond/3` и `written/2` — 200 на
    `:projected` и 202 на `:accepted`, `respond/3` — 204 на `:unchanged`;
  - тесты, которые сопоставляли `{:ok, version}` и `{:ok, {id, version}}` команд event-sourced
    агрегата, → `{:ok, {:accepted, ^id, version}}` и `{:ok, {:accepted, id, version}}`.

- **Компонент лежит у исполнителя, вход внешней системы — граница `MyAppIngest`**
  (`docs/rules/app/17-otp-concurrency.md`, «Дерево процессов», «Место компонента», «Наблюдение за
  процессами», «Фоновые задания»; `docs/rules/app/10-architecture.md`, «Top-level namespaces»,
  «Состав контекста», «Направления зависимостей», «Boundary»; `docs/rules/app/14-events-outbox.md`,
  «Подписчики», «DLQ в Postgres»; решение — `docs/adr/0040-component-at-executor.md`, дополняет
  ADR-0024 в пункте о месте компонента; от чьего имени исполняется задача —
  `docs/adr/0041-consequence-job-runs-as-system.md`). Компонент, который зовёт usecases, лежал в
  срезе своего инициатора, воркер — в срезе постановщика, задача по расписанию — в срезе `System`. С
  границей на контекст такой компонент делает инициатора зависимым от usecases исполнителя: с
  реакцией в своём контексте производитель события знает, кто на него реагирует, и замыкает цикл с
  реагирующим, которому нужны его события, а воркер у постановщика знает аргументы и ключ чужой
  задачи. Теперь компонент лежит у исполнителя: реакция — в реагирующем контексте, рядом с usecases,
  которые зовёт; воркер — в каталоге агрегата, чей usecase исполняет, а постановку исполнитель
  отдаёт своей функцией с аргументами — своими типами. Задача-следствие исполняется от системной
  учётной записи: права её автора проверены при постановке, а их перепроверка при исполнении
  отказала бы в том, что commit уже обещал; автор решения, нужный аудиту, — аргумент операции, а не
  `%Context{}`. Формат внешней системы и DLQ отклонённого — не модель контекста: их держит граница
  входа `MyAppIngest` рядом с web, с теми же запретами точки входа.

  Как править приложение (было → стало):
  - подписчик топика своего приложения в срезе инициатора, в `Common` или в контексте-производителе
    события → реакция в реагирующем контексте: каталог агрегата, чей usecase она зовёт,
    `<bc>/<aggregate>/<component>/`, при usecases нескольких агрегатов —
    `<bc>/reactions/<component>/`; корень — в `children/0` и `watch_list/0` объявлений реагирующего
    контекста; модули событий производителя — через его `exports`;
  - компонент контекста, который зовёт изменяющий usecase другого контекста, → реакция или воркер
    того контекста;
  - воркер `Oban.Worker` в срезе постановщика → `<Aggregate>.<Name>` в каталоге агрегата, чей
    usecase он исполняет (у операции над равноправными агрегатами — в каталоге операции);
    постановка — функция модуля воркера (`enqueue/N`), вызывающий зовёт её в своей транзакции;
    воркер, которого ставит другой контекст, — в `exports` исполнителя; `Oban.insert/2` с
    аргументами чужого воркера → его функция постановки;
  - задача по расписанию в срезе `System` → воркер в каталоге агрегата-исполнителя; модуль в
    `crontab` планировщика (`config/runtime.exs`) — под новым именем;
  - функция постановки с типом постановщика в аргументах → типы исполнителя; исполнителю нужны
    данные постановщика → реакция исполнителя на его событие;
  - задача-следствие, исполняемая от имени поставившего (`ContextFactory.as_user/1` с ID из
    `args`), → `ContextFactory.system/0`; `%Context{}` в её функции постановки → явный аргумент
    автора решения, если он нужен аудиту, — в операции исполнителя и в нагрузке его события;
    отложенная команда пользователя (отправка от его имени по расписанию, выгрузка его данных)
    по-прежнему исполняется от его имени;
  - задачи, уже стоящие в `oban_jobs`, хранят имя модуля воркера в колонке `worker`: переименование
    выкатывается, когда очередь старого имени опустела, либо вместе с `UPDATE oban_jobs SET worker`
    на новое имя;
  - подписчики топиков внешней системы, разбор её формата и дерево DLQ в контексте → граница
    `MyAppIngest`: корень `MyAppIngest` в `lib/my_app_ingest.ex` с
    `use Boundary, deps: [<контексты>, <подсистемы>], check: [aliases: true]`, корень компонента —
    `MyAppIngest.<Source>.Supervisor` в `lib/my_app_ingest/<source>/`; `repo:` литералом репозитория
    у `Core.Mq.Dlq.Writer`, `Core.Mq.Dlq.Reader` и `Core.Mq.Kafka.Reader` → опция компонента в
    `config/runtime.exs`; ошибки разбора её формата, которые строились каталогами агрегатов
    контекста, → каталог входа `MyAppIngest.Errors`; `MyAppIngest` — в `deps` корня `MyAppApp`,
    корни её компонентов — детьми `Application` после детей контекстов и в
    `MyAppApp.Application.watch_list/0`, её читатели — в провайдерах `readers:` и `kafka_readers:`;
  - при переносе реакции или входа строки `subscriber_name:` и `component:` не меняются: по ним
    живут смещения читателей Stream и Kafka, записи `mq_dlq` и ряды метрик; меняются только имена
    модулей и процессов.

- **Проверка доступа — порт `MyApp.Authz`, ключи пространств объявляет контекст**
  (`docs/rules/app/10-architecture.md`, «Top-level namespaces», «Состав контекста»,
  «Модуль-оглавление», «Направления зависимостей», «Обязательства перед библиотекой», «Файлы
  `config/`», «Boundary», «Проверка доступа», «Usecases»; `docs/rules/app/17-otp-concurrency.md`,
  «Дерево процессов»; `docs/rules/app/13-repos.md`, «Read-модель», «DI»;
  `docs/rules/app/19-testing.md`, «Проверка доступа»; `docs/rules/19-testing.md`, «Контрактные тесты
  behaviour»; `docs/rules/app/12-errors.md`, «Словарь `ns`»; решение —
  `docs/adr/0042-authz-port.md`, заменяет пункты ADR-0025 «механизм над моделью — подсистема» и
  «ключ механизма лежит у механизма»; несколько пространств, операции, общее чтение и 401 —
  `docs/adr/0046-authz-port-namespaces-ops.md`; тест доступа на модуль декларации и контрактный
  набор на дублёрах — `docs/adr/0052-authz-test-per-declaration-doubles-under-contract.md`; чтение
  для других контекстов без декларации —
  `docs/adr/0053-query-for-other-contexts-without-declaration.md`; сверка операций на сборке —
  `docs/adr/0054-authz-ops-checked-at-compile.md`).
  Механизм прав был подсистемой, которая читает контекст прав, а usecases контекста прав сами зовут
  механизм: с границей на контекст это цикл границ. Ключ пространства лежал в реестре механизма, и
  каждый новый агрегат правил центральный список, а тест любого usecase готовил роли, учётные записи
  и проекции контекста прав. Теперь проверка доступа — порт без `deps` на контексты: реализует его
  контекст прав или заглушка, реализацию называет ключ конфигурации, порт читает его в рантайме —
  литерал реализации `boundary` репортит. Ключи пространств, их описание и операции объявляет
  контекст в оглавлении, макрос декларации сверяет ключи при компиляции, а импортированный макрос
  `check_user` — ключ и операции (литерал) в строке вызова: необъявленная операция — ошибка сборки,
  а не 500 у usecase без теста; порт сверяет операции с реестром корня, корень склеивает реестр.
  Декларация стоит и на модуле общего чтения `<Aggregate>.Usecases` — со списком типов учётной
  записи, а второе пространство своего контекста usecase проверяет `check_user/3`. Чтение, которое
  контекст отдаёт другим контекстам, — модуль `Query` без декларации: доступ уже проверил usecase
  вызывающего, а своя проверка отказала бы ему без права на чужое пространство и замкнула бы
  рекурсию у реализации порта; ссылку точки входа на `Query` ловит правило `entry-query`
  `boundary_lint --consumer`. Отказ — `:access_denied` (403) или
  `:unauthorized` (401). Тест
  usecase идёт с моком порта, авторизацию модуля декларации держит интеграционный тест с боевой
  реализацией, операции — табличный тест в нём; общий контрактный набор — MUST на боевых реализациях
  и дублёрах одного behaviour, на моке — нет.

  Как править приложение (было → стало):
  - подсистема механизма прав (макрос декларации, проверка, реестр и каталог пространств) → порт
    `MyApp.Authz` в `lib/my_app/authz.ex`: `use Boundary, deps: [], exports: [Errors]`, behaviour
    `check/4` (первый аргумент — список типов учётной записи), макрос `use MyApp.Authz` с
    `account:` (атом или список), `namespace:` и `namespaces:`, импортирующий макросы
    `check_user/2` и `check_user/3`, `namespaces/0`, `registry!/1`, `validate!/0`; операции
    `check_user`, переданные переменной или вызовом функции, → литерал `~w(...)a` на месте вызова;
    проверка второго пространства своего контекста в usecase → ключ в `namespaces:` декларации и
    `check_user(:<ns>, ops, context)`; чтение нескольких акторов в `<Aggregate>.Usecases` →
    декларация на нём с `account: [<типы акторов>]`; декларация в тестовом модуле → убрать: usecase
    тестируется через свой модуль с моком порта; чтение для другого контекста с декларацией, которое
    отказывает вызывающему без права на пространство владельца или из реализации порта зовёт порт
    снова, → `<Aggregate>.Query` / `<ReadModel>.Query` без декларации в `exports` контекста; ссылка
    точки входа (`MyAppWeb`, `MyAppIngest`, `MyAppApp`, mix-таска) на `Query` → модуль usecases с
    декларацией; проверка над моделью прав → реализация
    `MyApp.Domain.<BC>.Authz` контекста прав с `@behaviour MyApp.Authz`; у приложения без модели
    прав — заглушка `MyApp.Authz.Stub`;
  - каталог ошибок отказа механизма → `MyApp.Authz.Errors`, отказ —
    `%Error{kind: :domain, code: :access_denied}`, а учётной записи нет или она заблокирована —
    `%Error{kind: :domain, code: :unauthorized}` (401);
  - ключ пространства в реестре механизма или `<Aggregate>.ns/0` → `authz_namespaces/0` оглавления
    контекста (`[<key>: {"<описание>", ~w(<операции>)a}]`); реестр, собранный обходом модулей или
    ручным списком, → `MyAppApp.authz_namespaces/0` склеивает `authz_namespaces/0` оглавлений
    через `MyApp.Authz.registry!/1`; каталог ролей → модель контекста прав, пространства и операции
    он берёт из `MyApp.Authz.namespaces/0`;
  - выбор реализации → `config :my_app, MyApp.Authz, impl: <реализация>,
    namespaces: {MyAppApp, :authz_namespaces, []}` в `config/config.exs`;
    `MyAppApp.Application.start/2` зовёт `MyApp.Authz.validate!/0` до подъёма дерева;
  - `deps` контекста на подсистему механизма или контекст прав ради проверки → `MyApp.Authz`;
    `deps` корня `MyAppApp` — плюс `MyApp.Authz`;
  - тест usecase с ролями и прогоном проекций контекста прав → мок
    `Mox.defmock(MyAppTest.Authz, for: MyApp.Authz)` в `test/support/mocks.ex`,
    `config :my_app, MyApp.Authz, impl: MyAppTest.Authz` в `config/test.exs`,
    `{:mox, "~> 1.2", only: :test}` в `deps`; тест макроса порта на фикстуре контекста — три случая
    `CompileError` (ключ вне декларации, необъявленная операция, операции не литералом); на каждый
    модуль декларации — интеграционный тест с `Mox.stub_with(MyAppTest.Authz,
    MyApp.Domain.<BC>.Authz)`: отказ без права и успех с ним, а
    операции модуля — таблицей в том же тесте; у приложения с заглушкой мок и интеграционные тесты
    доступа не нужны;
  - общий контрактный набор, который гонялся и на моке, → на боевых реализациях и дублёрах (своя
    реализация с поведением), на моке Mox — нет.

- **Очередь outbox — готовое дерево `Core.Outbox.Supervisor`, wake — по его отметке**
  (`docs/rules/14-events-outbox.md`, «Outbox lifecycle», «Единственность поллера»;
  `docs/rules/app/14-events-outbox.md`, «Единственность поллера», «Конфигурация»;
  `docs/rules/app/17-otp-concurrency.md`, «Готовое дерево без корня», «Очередь outbox»; решение —
  `docs/adr/0045-outbox-ready-tree.md`; один репозиторий и выключенное дерево без опций —
  `docs/adr/0050-outbox-tree-one-repo-disabled-bare.md`). Корень очереди писал каждый потребитель:
  порядок детей и две проверки старта держали ревью и ратчет, проверка единственности у большинства
  была своей копией с разной трактовкой пустого `DNS_CLUSTER_QUERY`. Wake после вставки читал имена
  поллеров из `config :core, Core.Outbox`, корень — из своего ключа, и их расхождение было видно
  только задержкой доставки до `poll_interval_ms`. Теперь очередь поднимает только дерево
  библиотеки: соединение → на каждый поллер его writer и сам поллер → cleaner под `rest_for_one`,
  проверки единственности на кластере и непересечения фильтров при старте, тумблер `enabled:` и
  `watch_list/1`. До подъёма детей дерево пишет в `:persistent_term` отметку с именами и фильтрами
  поллеров, и wake читает только её; `config :core, Core.Outbox` библиотека не читает нигде.
  `Core.Outbox.Poller` вне дерева не стартует — `ArgumentError`, поэтому приложение со старым корнем
  после обновления падает на старте, а не теряет wake молча.

  Как править приложение (было → стало):
  - рукописный корень очереди (`MyAppApp.Outbox.Supervisor` или `MyApp.Outbox.Supervisor`:
    writer → поллер(ы) → cleaner) → удалить; в `MyAppApp.Application` ребёнком —
    `{Core.Outbox.Supervisor, outbox_opts()}`, где `MyAppApp.Application.outbox_opts/0` собирает
    опции из `config :my_app, Core.Outbox.Supervisor`; соединение Stream, у которого других
    пользователей нет, → опция `connection: {Core.Mq.Stream.Connection, opts}` дерева;
  - `config :core, Core.Outbox` в `config/runtime.exs` → `config :my_app, Core.Outbox.Supervisor`:
    `enabled:`, `cluster_query:` (обязательна; прежнее значение `DNS_CLUSTER_QUERY`, `nil` — нет
    кластера; база `nil` в общей части блока, `DNS_CLUSTER_QUERY` — в prod-блоке), `allow_cluster:`
    (было `allow_cluster?:` у проверки), `poll_interval_ms:`, `idle_min_ms:`, `batch_size:`,
    `lock_duration_seconds:`, `max_attempts:`, `published_ttl_seconds:`, `cleaner_interval_ms:` —
    голыми положительными целыми, без `new!` в Prim; дефолтов у tunables нет, обязательны они только
    при `enabled: true`; `repo:` дерево не принимает — репозиторий поллеров и cleaner тот же,
    которым пишут записи, `Core.Config.outbox_repo/0` (`config :core, Core.Outbox.Repo`, по
    умолчанию `Core.Outbox.Repo.Pg`);
  - `poller_name:` / `pollers: [[name:, topics:]]` → `pollers:` дерева, элемент —
    `[name:, label:, topics:]` и ровно один из `writer: {Core.Mq.Stream.Writer, opts с name:}`
    (writer, который поднимало приложение, — теперь его поднимает дерево перед поллером) или
    `via: {Core.Mq.Kafka.Writer, client}` (процесс, которым владеет приложение); `label:` —
    строка, метка компонента; `delivery_module:` / `delivery:` поллера собирает дерево; поллер
    выключенного транспорта в список не входит — его топики ждут в `pending`;
  - `reference_prefix` из ключа очереди → в опции `writer:` элемента (`outbox_opts/0` вынимает его
    из ключа приложения, если он лежит там);
  - `context_factory:` поллеров и cleaner'а корня → одна опция `context_factory:` дерева; без неё
    дерево берёт `&Context.new/0` — контекст без системной учётной записи, и переход молча меняет
    контекст доставки и чистки; фабрика приложения — `&MyApp.ContextFactory.system/0`;
  - вызовы `Core.Outbox.check_singleton!/1` и `Core.Outbox.validate_partition!/1` → удалить:
    функций нет, обе проверки делает дерево; строку ратчета «корень очереди зовёт
    `check_singleton!/1`» и его тест — удалить;
  - тестовый overlay `config :core, Core.Outbox, enabled: false, poller_name: nil` →
    `config :my_app, Core.Outbox.Supervisor, enabled: false` — прочие опции выключенному дереву не
    нужны;
  - `watch_list/0` корня очереди → `Core.Outbox.Supervisor.watch_list(outbox_opts())` в склейке
    `MyAppApp.Application.watch_list/0`; метки компонентов — `outbox_connection`,
    `outbox_writer:<label>`, `outbox_poller:<label>`, `outbox_cleaner`: дашборды и алерты на
    прежние метки (`outbox_poller`, `outbox:poller` и т. п.) правятся при переезде.

- **Stream-читатели называются по транспорту, как читатели Kafka** (`Core.Mq.PromEx`,
  `Core.PubSub.MqSubscriberReliable.Supervisor`; `docs/rules/app/17-otp-concurrency.md`,
  «Объявления контекста»). Пара `readers` / `kafka_readers` называла транспорт только у одного:
  читатели различаются транспортом, потому что у каждого своя группа метрик. Имена по роли брокера
  (внутренний / внешний) библиотека не вводит — роль задаёт место кода (контекст или точка входа
  `MyAppIngest`), а не транспорт. Имена метрик не меняются. Правка у потребителя:
  - `Core.PubSub.MqSubscriberReliable.Supervisor.readers/1` → `stream_readers/1`;
  - опция `readers:` плагина `Core.Mq.PromEx` → `stream_readers:`; старый ключ плагин не читает, и
    polling-группа stream-читателей молча пропадает;
  - `readers/0` объявлений `<BC>.Supervision`, корней компонентов и провайдера читателей
    приложения → `stream_readers/0`.

### Новое

- **`Core.Helper.Lock.with_advisory!/4`** — сессионная advisory-блокировка одного соединения на
  всё время колбэка (`docs/rules/app/10-architecture.md`, «Usecases»; решение —
  `docs/adr/0048-bootstrap-session-lock.md`). Блокировка транзакции снимается на её commit, и
  задача, которая пишет несколькими транзакциями, теряла взаимоисключение после первой. Колбэк идёт
  в `repo.checkout/1`, его транзакции берут то же соединение; блокировка снимается в `after`,
  `lock_timeout` ставится на сессию только на время взятия; внутри транзакции — `ArgumentError`.
  Приложение: своя сессионная блокировка или одна транзакция ради взаимоисключения →
  `Core.Helper.Lock.with_advisory!(MyApp.Infra.DAO, key, fn -> … end)`.

- **`Core.Helper.StartOpts.process!/3` и `unique!/4`** — проверки готового дерева: процесс
  `{модуль, опции}` с `name:` атомом (`%{module:, opts:, name:}`, тип `StartOpts.process()`) и
  значения без повторов. Их держали копиями `Core.Outbox.Supervisor` и
  `Core.PubSub.MqSubscriberReliable.Supervisor`; своё дерево приложения берёт их вместо копии.

- **Нормы совместимости действуют с первого релиза приложения** (`docs/rules/app/00-index.md`,
  «Первый релиз»; решение — `docs/adr/0035-compatibility-after-first-release.md`). Первый релиз —
  один момент на приложение: первое из «появилась база, которую нельзя пересоздать» и «у любого
  контракта (API, топик, wire событий) появился потребитель вне команды». До него не действуют
  новый тег и апкаст на несовместимую правку события, неизменность golden-фикстур и применённых
  миграций, expand / contract, следующая версия API и миграция, заполняющая резервы ключа; базы
  после pull пересоздаются. Было — исключение неровное: история миграций — MAY, wire событий — MAY
  до выката контракта наружу с записью каждого случая в `DEBT.md`, остальные нормы исключения не
  имели. Исключения в `app/14` и `app/18` заменены ссылкой на общую норму; на неё же теперь
  ссылаются `app/13`, `app/15` и свод библиотеки (`14-events-outbox.md`, «Совместимость событий»).

  Новое требование к локальному своду: индекс `docs/rules/00-index.md` приложения MUST нести строку
  «Первый релиз: не состоялся» или «Первый релиз: <дата>, <версия>». Строки нет — нормы
  совместимости действуют, отсутствие не читается как «до релиза». `rules_lint.exs --consumer`
  отказывает, если строки нет, она не в одной из двух форм (`ГГГГ-ММ-ДД, X.Y.Z`) или их две: забытая
  строка иначе видна только ревью. Строки внутри блока кода — пример, а не состояние, и не
  считаются; строка в разметке (`**Первый релиз:**`) — нарушение формы.

  Как править приложение: было — строки `DEBT.md` на каждую правку до выката («строк с этим тегом
  не существует») и своя норма «до первого релиза» в локальном своде → стало — строка
  «Первый релиз» в локальном индексе, записи `DEBT.md` о правках до релиза и своя норма удаляются.

- **`DEBT.md` приложения — только отступления** (`docs/rules/app/00-index.md`, «`DEBT.md`
  приложения»): раздел называет, что не чинится, одну причину и условие снятия. Нормы яруса
  требовали записывать туда инвентарь и бэклог, и объём реестра перестал говорить о несогласии со
  сводом. Сняты два требования: перечень циклов компиляции (`app/20`, «Граф зависимостей»; их
  показывает `make xref`, норма о гейте на каскад остаётся) и запись пробелов покрытия (`app/19`,
  «Пробелы»; теперь — задача в трекере приложения, `DEBT.md` MAY ссылаться на его раздел).
  Неподключённый SDK трассировки (`app/21`), маркер `boundary-lint`, отклонение `poll_rate` и
  исключения ратчетов остаются строками `DEBT.md`: за ними стоит отступление от нормы.

  Как править приложение: было — раздел `DEBT.md` с перечнем циклов, разделы о ненаписанных тестах
  и отложенной функциональности → стало — перечень циклов удаляется, пробелы покрытия и отложенная
  функциональность переносятся задачами в трекер, у оставшихся разделов — причина и условие снятия.

- **Три узких случая перестали быть отступлениями.**
  - Bang в `evolve/2` (`docs/rules/20-agreements.md`, «Safe vs bang»; `docs/rules/app/11-domain.md`,
    «Event-sourced»): исключение расширено с конверсии Prim до любой чистой операции над событием и
    константами кода (Prim, реестр, заданный литералом в коде). Довод прежний — колбэк возвращает
    голое состояние, вернуть `{:error, _}` ему некуда.
  - Выборка кандидатов через ReadRepo (`docs/rules/13-repos.md`, «Read (`<Aggregate>.ReadRepo`)»;
    `docs/rules/app/13-repos.md`, «Write и read»): изменяющий фоновый прогон MAY выбирать кандидатов
    через ReadRepo, если в мутацию уходят только id и версия, а каждый кандидат читается и
    сохраняется отдельным load/save в одной функции. Пачка через Repo оседала эталоном в `Repo.Sc`
    на всё задание; View в мутацию по-прежнему не уходит.
  - Read-модель с доменным значением (`docs/rules/app/13-repos.md`, «Read-модель»;
    `docs/rules/app/16-caching.md`, «Когда кешировать»): read-модель без таблицы, которую не отдаёт
    граница, MAY возвращать неизменяемое доменное значение (не агрегат) вместо View из примитивов и
    кешировать его так же. Презентер по-прежнему получает только View.

  Как править приложение: было — строки `DEBT.md` об этих трёх случаях → стало — строки
  удаляются, код не меняется, если выполнены условия MAY.

### Изменения контракта макросов

- **`use Core.Prim.UUID, version: :external` — внешний идентификатор.** Id потока event-sourced
  агрегата, чей неизменяемый естественный ключ — сам UUID внешнего источника, уникальный на все виды
  агрегатов из этого источника, MAY быть этим UUID как есть (`docs/rules/app/13-repos.md`,
  «Уникальность без индекса состояния»; решение — `docs/adr/0036-stream-id-external-uuid.md`).
  UUIDv5 от такого ключа дал бы второй идентификатор того же объекта, а Prim с генерирующей
  версией и `check_version: false` генерирует `new/0`, которым id выпускается в обход источника, и
  компилятор этого не видит. У `version: :external` нет ни `new/0`, ни `from_key/1` — вызов
  `new/0` ловится на сборке; разбор принимает UUID любой версии; `check_version:`, `namespace:` и
  `scope:` рядом с ним — `CompileError`. Прочие значения `version:` не меняются.

  Как править код потребителя, у которого Prim над UUID источника:

  ```elixir
  # было
  use Core.Prim.UUID,
    name: first_line(@moduledoc),
    version: 1,
    check_version: false

  # стало
  use Core.Prim.UUID,
    name: first_line(@moduledoc),
    version: :external
  ```

  Вызовы `Agg.ID.new()` такого Prim после правки — предупреждение компилятора: id берётся из
  источника через `Agg.ID.new/1`, в фикстурах — `Ecto.UUID.generate() |> Agg.ID.new!()`. `:external`
  описывает происхождение значения, а не роль: им объявляется и ссылка агрегата на объект источника,
  которая id потока не является (`docs/rules/11-domain.md`, «Prim (value object)»).

- **`use Core.Es.Outbox` генерирует `topic/0`.** Модуль `<Aggregate>.Outbox` отдаёт топик из опции
  `topic:` строкой (`docs/rules/14-events-outbox.md`, «Aggregate → Outbox.Record»). Подписчик на
  топик своего приложения берёт его оттуда, а модуль outbox входит в `exports`
  контекста-производителя (`docs/rules/app/14-events-outbox.md`, «Топики и запись в очередь»):
  литерал топика в контексте подписчика не узнаёт о переименовании в `use Es.Outbox`, и подписчик
  молча остаётся читать старый топик. Строка — та же форма, что у `topic:` подписчика; читателю
  брокера топик — `Core.Mq.Topic.new!/1` над ней.

  Как править подписчик на топик своего приложения:

  ```elixir
  # было
  reader: {Core.Mq.Stream.Reader, topic: Core.Mq.Topic.new!("orders"), …},
  subscriber: [topic: "orders", …]

  # стало
  reader: {Core.Mq.Stream.Reader, topic: Core.Mq.Topic.new!(Order.Outbox.topic()), …},
  subscriber: [topic: Order.Outbox.topic(), …]
  ```

  и `Order.Outbox` — в `exports` оглавления контекста-производителя `MyApp.Domain.Orders`. Своя
  функция `topic/0` в модуле outbox сталкивается с генерируемой: её нужно убрать. Топик в паттерне
  головы подписчика или в опции его макроса — атрибутом `@topic Order.Outbox.topic()`, а не
  литералом: сборка пересобирает подписчика при смене топика производителя.

## 0.10.0

### Ломающие изменения контракта

- **Адаптер Kafka — на клиенте `:brod` вместо `:klife`.** Читать с кластера без KIP-848 `:klife`
  может только через свои внутренние модули; `:brod` читает партицию без consumer group публичным
  API, а два клиента к одному кластеру — две конфигурации подключения и два набора нативных
  зависимостей. Решение и отвергнутые варианты — `docs/adr/0034-kafka-adapter-on-brod.md`.
  `put` / `put_many` по-прежнему публикуют строго по порядку со стопом на первой ошибке, ключ
  попадает в ту же партицию, что и раньше, и что у Java-клиентов (murmur2 `DefaultPartitioner`).

  Правка `deps`: было — `{:klife, "~> 1.2"}` → стало — `{:brod, "~> 4.7"}`. Обязательная нативная
  зависимость — `crc32cer`; `snappyer` больше не обязателен, кодеки сжатия (`snappyer`, `lz4b`,
  `ezstd`) объявляются по выбору. `Core.Mq.Kafka.ensure_available!/0` проверяет `:brod`.

  Правка клиента и handle: было — модуль `use Klife.Client, otp_app: :my_app` с конфигурацией
  в `config :my_app, MyApp.Kafka` и handle `Kafka.Writer.put_many(MyApp.Kafka, messages)` → стало —
  клиент `:brod` в дереве приложения, handle — его id:
  `{:brod, :start_link_client, [endpoints, MyApp.Kafka, [auto_start_producers: true]]}` и
  `Kafka.Writer.put_many(MyApp.Kafka, messages)`. Подключение, SASL и TLS переписываются в опции
  клиента `:brod` (README, «Опциональные зависимости»).

  Идемпотентного продюсера у `:brod` нет: повтор отправки внутри клиента может задвоить запись.
  Outbox и без того at-least-once — подписчик обязан быть идемпотентным.

  `body: ""` — `{:error, %Error{code: :kafka_publish_failed, detail: :empty_body}}` до отправки:
  `:brod` пишет пустое значение как null, и сообщение стало бы tombstone, молча удаляющим ключ
  компактного топика. Было — пустое тело публиковалось.

  `detail` ошибки `:kafka_publish_failed` — причины `:brod`: было — `:unknown_metadata_for_topic`
  → стало — `:unknown_topic_or_partition`; `{:error_code, code}` — код брокера атомом
  (`:message_too_large`), а не числом; клиент не запущен — `:client_down`. Разбор `detail` на
  call site правится по этим формам.

- **`Mq.Message` моделирует запись чужого топика: `nil`-тело, байтовый ключ, любые имена
  заголовков, позиция источника.** Библиотека читает топики, которыми не владеет: ключ с Schema
  Registry — Avro-байты, имена заголовков задаёт владелец топика, удаление в компактном топике —
  запись без значения. Решение и отвергнутые варианты —
  `docs/adr/0032-mq-message-models-foreign-topic-record.md`.

  - `Message.body :: binary() | nil`: `nil` — tombstone. `Kafka.Writer` публикует его как
    удаление, `Kafka.Reader` отдаёт пустое значение как `nil`. `from_message` подписчика: было —
    тело всегда `binary()` → стало — клоза на `%Mq.Message{body: nil}`.
  - `Mq.Key` — непустые байты без предела длины и без UTF-8; модуль и API (`new/1`, `value/1`)
    прежние. Код, выводящий `Mq.Key.value/1` в лог или JSON, проверяет `String.valid?/1`.
  - `Mq.HeaderKey` — любая непустая строка UTF-8 в lowercase (было — `^[a-zA-Z0-9._-]+$` до 100
    символов). `Message.new/4,5` принимает заголовки и списком пар: при повторе имени — последнее
    значение, `nil`-значение — `""`.
  - `Message.position :: Mq.Position.t() | nil` (`%Mq.Position{partition:, offset:}`) и
    `Message.new/5` с позицией пятым аргументом. `Stream.Reader` заполняет смещение при
    `partition: nil`, у публикуемого сообщения — `nil`. Код, матчащий `%Mq.Message{}` целиком
    литералом, дополняется полем.
  - `Stream.Codec.encode/1` на tombstone, ключе или значении заголовка не в UTF-8 —
    `{:error, _}` (`:invalid_body`, `:invalid_key`, `:invalid_headers`): было — исключение или
    `:encode_failed`. Выброс такого сообщения в Stream-DLQ отказывает, и оно остаётся без commit.

- **Таблицы читателя Kafka — миграция потребителя.** `Core.Mq.Kafka.Reader` хранит смещения и
  аренду топика в БД приложения (`mq_kafka_offsets`, `mq_kafka_leases`). Приложение, которое
  поднимает читатель, заводит миграцию со своим timestamp и делегирует DDL
  `Core.Mq.Kafka.Migration` (`defdelegate up/down`, README, «Миграции»); без читателя миграция
  не нужна.

- **Метка `reason` у `mq_subscriber_dlq_total`** (`rejected` — отказ обработчика `{:reject, _}`,
  `exhausted` — исчерпание `max_attempts`): выброс по отказу и после повторов требуют разного
  разбора, а ряд без метки их не различает. Метка делит ряд надвое. Запрос без агрегации по меткам
  правится: было — `my_app_prom_ex_mq_subscriber_dlq_total{topic="orders"}` → стало —
  `sum by (topic, dlq_topic) (my_app_prom_ex_mq_subscriber_dlq_total{topic="orders"})`; алерт
  `MqSubscriberDlq` из `docs/rules/21-observability.md` уже агрегирует и не меняется.

### Новое

- **`Core.Mq.Kafka.Reader`** — `Mq.ReaderReliable` для Kafka: `Core.PubSub.MqSubscriberReliable`,
  `{:skip, _}` с commit и путь DLQ работают поверх Kafka. Подписка на `brod_consumer` каждой
  партиции без consumer group — работает на любой Kafka ≥ 0.11, в том числе без KIP-848; одна
  активная нода на топик по аренде с fencing-токеном, смещения — в таблице БД приложения, без
  смещения — чтение с начала топика (`initial_offset:`). Сообщение несёт ключ, заголовки, тело
  как есть и позицию (партиция, смещение). Смещение вне лога — `error` и переподписка с начала,
  событие `[:core, :mq, :kafka, :offset_reset]`. Решение и цена —
  `docs/adr/0033-kafka-reader-without-consumer-group.md`. `Core.Mq.Kafka.ensure_available!/0`
  проверяет и читателя.

  Метрики чтения — в `Core.Mq.PromEx`: смещения читателя не видны мониторингу групп брокера, и
  отставание видно только по ним. Счётчики `mq_kafka_offset_reset_total{topic}`,
  `mq_kafka_decode_drop_total{topic}`, `mq_kafka_read_errors_total{topic, reason}` и
  `mq_kafka_commit_errors_total{topic, reason}` — по событиям читателя `offset_reset`,
  `decode_drop`, `read_error`, `commit_error`; серии засеваются нулём при старте читателя. Опция
  `kafka_readers:` плагина (провайдер — `Core.PubSub.MqSubscriberReliable.Supervisor.kafka_readers/1`)
  строит gauge'и `mq_kafka_reader_lease{component, topic}` и по партиции
  `mq_kafka_reader_lag_messages` / `mq_kafka_reader_lag_seconds`; отставание снимает владелец
  аренды, нода без неё отдаёт нули. Алерты `MqKafkaReaderLagging`, `MqKafkaReaderBacklog`,
  `MqKafkaReaderNoLease`, `MqKafkaOffsetReset`, `MqKafkaReadErrors`, `MqKafkaCommitErrors` и
  Kafka-вариант `MqDecodeDrops` — `docs/rules/21-observability.md`, «Отставание чтения Kafka».
  Подключение: было — `{Core.Mq.PromEx, readers: …}` → стало — плюс
  `kafka_readers: {MyApp.PromEx.Mq, :kafka_readers, []}`, провайдер склеивает `kafka_readers/1`
  деревьев подписчиков (`docs/rules/app/17-otp-concurrency.md`, «Наблюдение за процессами»).

- **`Core.Mq.Kafka.Partitioner`** — раскладка ключа по партициям, совместимая с
  `DefaultPartitioner` Kafka (`partition/2`, `murmur2/1`). Клиента не требует и компилируется
  всегда.

- **Фильтр `filter:` у `Core.PubSub.MqSubscriberReliable`** — предикат `Mq.Message.t() -> boolean()`
  по заголовкам, ключу и топику до `from_message`. Раньше решение «пропустить» принимал только
  `on_message`, то есть после декодирования тела, которое фильтр по заголовкам и должен сэкономить.
  `false` коммитит offset без `from_message` и без span'а `"process <topic>"`; исход `run_once/1` и
  метка `result` у `mq_subscriber_cycles_total` — `filtered`, отдельно от `{:skip, _}` обработчика
  (`processed`). Исключение в фильтре и не-boolean — ошибка обработки без commit, с повторами и
  выходом в DLQ. Без опции подписчик пропускает всё, как раньше; опция проходит и через
  `MqSubscriberReliable.Supervisor`. Правка подписчика, которому хватает заголовков: было —
  `on_message` возвращает `{:skip, :irrelevant_event}` по `message.headers` после разбора тела →
  стало — `filter: &(&1.headers["type"] in @types)`, `from_message` видит только нужное
  (`docs/rules/app/14-events-outbox.md`, «Подписчики»).

- **Отказ без повторов `{:reject, %Error{}}` у `Core.PubSub.MqSubscriberReliable`** — исход
  `on_message` (`PubSub.handler_result()`) и `from_message` (новый тип
  `PubSub.decode_result(message)`) для сообщения, которое не обработать никогда: тело не
  разбирается, запись нарушает инвариант. Раньше такое сообщение проходило `max_attempts`
  повторов с backoff до `retry_max_ms`, и всё это время партиция стояла. Отказ публикует сырое
  сообщение в DLQ сразу и коммитит offset; исход `run_once/1` — `:dlq`. Отказ отличим от
  исчерпания попыток: заголовок DLQ-сообщения `x-dlq-reason` (`rejected` / `exhausted`), ключ
  `reason` в metadata `[:mq, :subscriber, :dlq]`, метка `reason` у `mq_subscriber_dlq_total`,
  атрибут `core.pubsub.dlq_reason` span'а `"process <topic>"`. Без `dlq_writer` отказ — как
  исчерпание попыток без DLQ: `error` в лог, без commit, повторы. Правка подписчика: было — неразбираемое тело даёт
  `{:error, _}` (повторы) или `{:skip, :unprocessable}` (сообщение теряется) → стало —
  `{:reject, error}` при настроенном `dlq_writer` (`docs/rules/app/14-events-outbox.md`,
  «Подписчики»).

- **DLQ подписчиков в Postgres — `Core.Mq.Dlq`.** Топики внешнего источника принадлежат не
  потребителю: завести рядом `<topic>.dlq` он не может, а Stream-DLQ не принимает tombstone и
  байтовый ключ. `Core.Mq.Dlq.Writer` — `Mq.Writer` в таблицу `mq_dlq` БД приложения, подключается
  `dlq_writer:` подписчика: строка `dead` с топиком источника, ключом, заголовками, телом, позицией
  источника (`NULL`, если адаптер её не отдал), причиной (`x-dlq-reason`), ошибкой и временем.
  Оператор возвращает записи в обработку — `mix mq.dlq.requeue --all` / `--topic <топик>` /
  `--id <id>` или `Core.Mq.Dlq.Release.requeue/2` в задаче релиза; `Core.Mq.Dlq.Reader` —
  `Mq.ReaderReliable` из таблицы, под подписчиком с тем же обработчиком, что у исходного топика;
  `commit` помечает запись `processed`, не удаляя. Tombstone, байтовый ключ, `key: nil` и значения
  заголовков не в UTF-8 переживают выброс и перечитывание без искажения. Подписчик теперь
  передаёт в DLQ-сообщение позицию источника; writer'ы брокеров её по-прежнему не читают.

  Подключение: миграция со своим timestamp, делегирующая `Core.Mq.Dlq.Migration` (README,
  «Миграции»); было — `dlq_writer: {Core.Mq.Stream.Writer, …}` у подписчика на Kafka → стало —
  `dlq_writer: {Core.Mq.Dlq.Writer, repo: MyApp.DAO, subscriber_name: …, name: …}` и отдельное
  дерево перечитывания (`docs/rules/app/14-events-outbox.md`, «DLQ в Postgres»). Метрика —
  опция `dlq_repo:` плагина `Core.Mq.PromEx`: gauge `mq_dlq_count{subscriber, topic, status}`;
  алерт `MqDlqRequeuedStuck` — `docs/rules/21-observability.md`, «Рекомендованные алерты».

## 0.9.0

### Ломающие изменения контракта

- **`wait` в `Prefer` принимает десятичную дробь; поле `%Core.Web.Prefer{}` — `wait_ms`**
  (`docs/rules/app/15-web-api.md`, «Ожидание проекции»). Клиенту нужно ждать проекцию меньше секунды,
  а RFC 7240 даёт `wait` только целым: `wait=0.2` был неразборчив, игнорировался, и клиент ждал полный
  предел хелпера. Теперь `wait=N` MAY с дробной частью — шире RFC, точность — миллисекунда, разряды
  дальше округляются вверх (положительное `N` не становится нулём, `wait=0.0` — как `wait=0`).
  `Core.Web.Prefer.applied/3` сообщает применённое тоже с дробной частью и без округления предела
  вверх: было — `wait=1` при пределе 50 мс → стало — `wait=0.05`; целое по-прежнему без точки.
  Решение и отвергнутые варианты — `docs/adr/0031-prefer-wait-accepts-decimal.md`.

  Правка кода нужна, только если он матчит поле структуры: было — `%Core.Web.Prefer{wait: seconds}`
  в секундах → стало — `%Core.Web.Prefer{wait_ms: ms}` в миллисекундах. Хелпер `MyAppWeb.Accepted`,
  который зовёт `parse/1`, `mode/2` и `applied/3`, не меняется.

  Правка операций — описание параметра-заголовка `Prefer` в `MyAppWeb.Schemas.Prefer`, если оно
  называет `N` целым или задаёт `pattern`: было — «`wait=N`, `N` — целые секунды» → стало — «`N` —
  секунды, MAY с дробной частью (`wait=0.2`)».

## 0.8.0

### Ломающие изменения контракта

- **`Core.PromEx.Safe.execute/4` и `collect/4` вместо `/2`.** Обёртка сбора теперь эмитит
  событие отказа, и ей нужны имя плагина для события и закрытое имя polling-группы для тега
  `collector` (пункт «Отказ сбора gauge'ей» ниже). Свой плагин потребителя, зовущий `Safe`: было —
  `Safe.execute("my label", fun)` → стало — `Safe.execute(:my_plugin, :my_group, "my label", fun)`
  и `Safe.error_metric(metric_prefix, :my_plugin)` в event-метриках плагина.

- **Ожидание проекции после команды управляется заголовком `Prefer` клиента**
  (`docs/rules/app/15-web-api.md`, «Ожидание проекции»). Ярус обязывал каждую команду event-sourced
  агрегата ждать проекцию до ответа, даже когда клиенту read-модель после команды не нужна, — он
  платил за это временем ответа до таймаута хелпера. Теперь без заголовка поведение прежнее
  (дождался — 200, нет — 202), а клиент отказывается от ожидания или ограничивает его по RFC 7240:
  `Prefer: respond-async` (и `wait=0`) — сразу 202 с `{id, version}` без `await`, `wait=N` — ждать не
  дольше `min(N с, предел хелпера)`; применённое сервер сообщает в `Preference-Applied` по итоговому
  статусу (`respond-async` — только на 202). Без ожидания ответ всегда 202 — 200 по-прежнему значит
  «`GET` уже видит запись». `Prefer` MUST понимать каждая команда event-sourced агрегата; usecase
  проекцию не ждёт ни на одной границе
  (`docs/rules/app/10-architecture.md`, «Usecases»; `docs/rules/22-projections.md`,
  «Read-after-write»). Решение и отвергнутые варианты — `docs/adr/0030-prefer-controls-projection-await.md`.

  Правка хелпера `MyAppWeb.Accepted`: было — `respond(conn, awaited, {id, version}, render)` и
  `written(conn, awaited, id, version)` с результатом ожидания → стало — колбэк ожидания вместо
  результата; хелпер разбирает `Prefer` через `Core.Web.Prefer`, ставит `Preference-Applied` и зовёт
  колбэк с таймаутом из `Core.Web.Prefer.mode/2` либо не зовёт вовсе. Пока хелпер не переведён —
  строка `DEBT.md` приложения.

  Правка экшенов: было — `MyAppWeb.Accepted.respond(conn, Projection.await(Agg, id, 5_000), …)` →
  стало — `MyAppWeb.Accepted.respond(conn, &Projection.await(Agg, id, &1), …)`; то же у `written/4`.
  Сборка сверяет агрегат и ID и внутри захвата; ID по-прежнему сужен до `%Agg.ID{}`.

  Правка операций: параметр-заголовок `Prefer` и заголовок ответа `Preference-Applied` на 200 и 202
  каждой команды event-sourced агрегата — общими определениями `MyAppWeb.Schemas.Prefer` в корне web.
  Тест хелпера как чистой функции проходит три ветки `Prefer` (`docs/rules/app/19-testing.md`,
  «Event sourcing»).

### Новое

- **`name:` в `watch:` у `Core.Workers.PromEx` принимает `GenServer.name()`**
  (`docs/rules/app/17-otp-concurrency.md`, «Наблюдение за процессами»). Элемент был
  `%{component, name: atom()}` с `Process.whereis/1`, и процесс под `{:via, …}` (`Oban` — через
  `Oban.Registry`) под наблюдение не вставал: `WorkerDown` его падения не ловил. Теперь имя
  разрешает `GenServer.whereis/1` — атом, `{:global, _}` и `{:via, _, _}`. Незапущенный или
  отвечающий исключением реестр даёт сэмпл отсутствующего процесса (`up` 0), а не отказ всего цикла;
  процесс на другой ноде кластера — `up` 1 с mailbox и памятью 0: их публикует его нода. Метка
  `component`, имена метрик и сведение элементов с одной меткой не менялись. Атомарный `name:`
  работает как раньше; новый элемент: `%{component: "oban", name: Oban.Registry.via(Oban)}`.

- **Алерты на единичное событие поднимаются на первое событие новой серии счётчика**
  (`docs/rules/21-observability.md`, «Первое событие серии счётчика»). Серия `counter` появляется
  после первого события сразу с 1, и `increase(x[5m]) > 0` этот инкремент не видел: единичное
  сообщение в DLQ или единичный отказ публикации после старта ноды проходили молча. Засеять эти
  серии нулём нельзя — у всех шести счётчиков есть открытая метка (`topic`, `dlq_topic`, `cache`).
  Условия `OutboxFailedDelivery`, `MqPublishErrors` (и варианта Kafka), `MqDecodeDrops`,
  `MqSubscriberDlq`, `CacheUnavailable`, `CacheStoreErrors` получили правую ветку — серию, у которой
  не было точек окно назад: `last_over_time(x[5m] offset 5m)`, фильтр повторён в каждом `x`.
  Мгновенный `x offset 5m` не годится: единичный пропуск скрейпа оставляет staleness marker, и через
  окно алерт поднялся бы по каждой ненулевой серии цели. Цена — ложное срабатывание после разрыва
  скрейпа дольше окна. Решение и отвергнутые варианты — `docs/adr/0029-counter-first-event.md`.

  Правка правил алертов у себя: было — `sum by (topic, dlq_topic)
  (increase(my_app_prom_ex_mq_subscriber_dlq_total[5m])) > 0` → стало — то же
  `or sum by (topic, dlq_topic) (my_app_prom_ex_mq_subscriber_dlq_total unless
  last_over_time(my_app_prom_ex_mq_subscriber_dlq_total[5m] offset 5m)) > 0`; для остальных пяти —
  строки таблицы.
  Код и конфигурацию `Core.*.PromEx` менять не нужно.

- **Отказ сбора gauge'ей: `…_collect_errors_total{collector}` и алерт `PromExCollectFailing`**
  (`docs/rules/21-observability.md`, «Рекомендованные алерты»). Сбор polling-метрик под
  `Core.PromEx.Safe` при недоступной БД или провайдере писал `warning` и ничего не эмитил: gauge
  держал последнее значение, и `EsProjectionLagging`, `OutboxOldestNewHigh` и соседи молчали ровно
  тогда, когда что-то сломано. Теперь каждый пропущенный цикл, кроме `warning`, считает счётчик
  `my_app_prom_ex_<плагин>_collect_errors_total{collector}` — он объявлен во всех пяти плагинах
  (`Core.Es.PromEx`, `Core.Mq.PromEx`, `Core.Outbox.PromEx`, `Core.Cache.PromEx`,
  `Core.Workers.PromEx`), `collector` — имя polling-группы: `projections`, `processes`, `readers`,
  `queue`, `sizes`, `workers`; отказ одного reader'а засчитывается группе `readers`. Счётчик, а не
  gauge времени последнего успешного сбора: у gauge нет серии, если сбор не удался ни разу с
  запуска ноды, — решение в moduledoc `Core.PromEx.Safe`. Норма `docs/rules/app/21-observability.md`
  о сбое провайдера уточнена: сбой виден `PromExCollectFailing`.

  Что завести у себя: алерт `PromExCollectFailing` из таблицы со своим `for:`. Конфигурацию
  плагинов менять не нужно.

- **Исход резерва ключа: `my_app_prom_ex_es_key_reservation_total{scope, result}` и алерт
  `EsKeyReservationUnresolved`** (`docs/rules/21-observability.md`, «Рекомендованные алерты»).
  `:reservation_unresolved` у `Core.Es.KeyReservation` — аномалия состязания (`:app`), но уходила
  только вызывающему: рост таких отказов был виден лишь по ошибкам на границе. Теперь итоговый исход
  каждого `{:reserve, value}` эмитит telemetry `[:es, :key_reservation]` с метаданными `scope` и
  `result` (`:reserved` / `:taken` / `:unresolved`), а event-группа `Core.Es.PromEx` считает его
  счётчиком `my_app_prom_ex_es_key_reservation_total`. Повтор внутри резерва второго события не
  даёт, `:release` и `:keep` событий не дают; значения ключа и `aggregate_id` в метках нет — ПДн и
  растущая кардинальность. Условие алерта — с правой веткой `x unless last_over_time(x[5m] offset
  5m)`: отказ единичный, а серии нулём засеять некому — у резервов нет процесса-владельца.

  Что завести у себя: алерт `EsKeyReservationUnresolved` из таблицы. Код и конфигурацию
  `Core.Es.PromEx` менять не нужно — метрика строится всегда.

- **Метрики сигнала чекпоинта и алерт `EsProjectionSignalLost`** (`docs/rules/22-projections.md`,
  «Эксплуатация»). Потеря соединения слушателя `Core.Es.Projection.Listener` и `LISTEN` за pgbouncer
  в transaction mode не были видны ничем: `await` молча доходил шагами страховки. Теперь event-группа
  `Core.Es.PromEx` отдаёт `es_projection_signal_sent_total` — сигналы, отправленные пачками читателей
  ноды после commit, — и `es_projection_signal_received_total` — полученные её слушателем, обе с
  меткой `repo`. Каждая слушающая нода получает все уведомления канала, поэтому нода, не получившая
  ничего, пока кластер отправлял, — отказ быстрого пути. Слушатель засевает обе серии нулём при
  старте; при `notifications: false` серий нет. Флаг подписки не ловит pgbouncer, где `LISTEN`
  проходит, а уведомления теряются, — решение и отвергнутые варианты —
  `docs/adr/0028-checkpoint-signal-observability.md`.

  Что завести у себя: алерт `EsProjectionSignalLost` из таблицы «Эксплуатация» со своим `for:` и
  тест `promtool test rules` по примеру оттуда. Код и конфигурацию `Core.Es.PromEx` менять не
  нужно — метрики строятся всегда.

- **`Core.Web.Prefer` — разбор заголовка `Prefer` (RFC 7240) для ожидания проекции.** `parse/1`
  разбирает значения заголовков (`respond-async`, `wait=N`; регистр, кавычки и параметры после `;`
  учтены, неизвестное и неразборчивое игнорируется, из повторов учитывается только первое),
  `mode/2` при серверном пределе отдаёт `:respond_async | {:wait, ms}`, `applied/3` — значение
  `Preference-Applied` по итоговому статусу 200 / 202 либо `nil`.

## 0.7.0

### Ломающие изменения контракта

- **Создание отвечает `{id, version}` / `{id}` общими схемами корня web**
  (`docs/rules/app/15-web-api.md`, «Раскладка», «Controller», «Ожидание проекции»). Ярус описывал
  ответ команды event-sourced агрегата представлением, а создание не выделял: версию после создания
  клиент не угадает (создание пишет несколько событий), без неё не пошлёт следующий `If-Match`, а
  202 с `{id, version}` отдавал её только тогда, когда представление не готово. Теперь создание
  event-sourced агрегата ждёт проекцию, как любая команда, и отвечает `{id, version}` одной схемой
  `MyAppWeb.Schemas.Written` на 200 и на 202 — статус несёт готовность представления. Ответ собирает
  `MyAppWeb.Accepted.written/4` (`conn`, результат ожидания, `id`, `version`) рядом с `respond/4`;
  операция команды объявляет `Written` в `accepted:`, операция создания — ещё и в `ok:`. Создание
  state-stored агрегата отвечает `{id}` схемой `MyAppWeb.Schemas.Created`. `Written` и `Created`
  MUST лежать в корне `MyAppWeb.Schemas` при любом числе поверхностей — исключение из лестницы схем.
  Решение и отвергнутые варианты — `docs/adr/0027-create-responds-id-and-version.md`.

  Правка экшена создания event-sourced агрегата: было — `json(conn, Response.success(%{id: …}))`
  или представление после ожидания → стало — `{:ok, {id, version}}` из usecase и
  `MyAppWeb.Accepted.written(conn, Projection.await(Agg, id, timeout), id, version)` в `defp` с
  суженным ID.

  Правка операций: схема 202 любой команды event-sourced агрегата, своя у ресурса или версии →
  `MyAppWeb.Schemas.Written` в `accepted:`; схема `{id}` state-stored создания в namespace
  поверхности → `MyAppWeb.Schemas.Created`. Строка `DEBT.md` приложения об ответе создания
  `{id, version}` вместо представления снимается.

## 0.6.0

### Ломающие изменения контракта

- **Путь файла = имя модуля, модуль-оглавление и направления зависимостей контекста:
  `boundary_lint --consumer` проверяет раскладку `lib/`** (`docs/rules/app/10-architecture.md`,
  «Раскладка»). Таблица namespaces и деревья файлов свода потребителя не несли модальности и
  формально были пояснением, а модуль не по пути не находился по имени ни читателем, ни агентом.
  Теперь путь файла от `lib/` MUST совпадать с `Macro.underscore` имени модуля (`MyApp.HTTPClient` —
  `lib/my_app/http_client.ex`), в файле MUST быть один верхнеуровневый модуль (вложенные следуют за
  родителем), mix-таска лежит по конвенции Mix (`Mix.Tasks.Foo.Bar` — `lib/mix/tasks/foo.bar.ex`).
  Проверка включена сразу ошибкой шага `boundary-check`; событие и команда, вложенные в семейство
  `<Aggregate>.Event` / `<Aggregate>.Cmd`, — нарушение `module-path`; правила видят и вложенные
  модули, `defprotocol` и `defimpl` (ссылки `defimpl` — ссылки модуля из `for:`), а файл, который не
  разбирается, даёт код 2 с путём; `test/` проверяется, как и прежде, только на DI. Таблица
  namespaces дополнена `MyApp.StreamID`, `MyApp.MetricsServer`, `MyApp.Release`, `Mix.Tasks.*`; явно
  записано: потребитель — один Mix-проект, один `otp_app`, один `DAO`, umbrella не поддерживается.
  Решение и отвергнутые варианты — `docs/adr/0023-consumer-layout-enforced.md`.

  Bounded context состоит из `<BC>.Common` и срезов: срез — операции одного инициатора (роли
  пользователя или системного процесса, `System` — пример), модулей в корне контекста нет (правило
  `bc-root`: срез — namespace, объявленный модуль `MyApp.Domain.<BC>.<X>` при `X` не `Common` —
  модуль в корне; ссылки на него правила срезов не считают), часть приложения без агрегатов MUST
  быть подсистемой `MyApp.<Subsystem>`, а не контекстом; аксессор текущего пользователя без агрегата
  учётной записи — в подсистеме `MyApp.Auth` («Состав контекста», `docs/rules/app/11-domain.md`,
  «Context»). Тип, который вводит модель контекста и который его агрегат хранит в состоянии, MUST
  лежать в `<BC>.Common` этого контекста, а механизм над моделью (макрос DSL, проверка, реестр
  механизма) SHOULD быть подсистемой — кроме билдера, который модель сама подключает, и реестра
  адаптеров одного контекста; собственный тип подсистемы остаётся в ней, значение, общее нескольким
  контекстам, — в `Common` контекста, который его вводит. Ключ механизма, который агрегат сам не
  читает, а читают механизм и его декларации в usecases (`<Aggregate>.ns/0`), MUST лежать у
  механизма, а не в агрегате. Два контекста SHOULD NOT ссылаться друг на друга напрямую: взаимные
  ссылки — признак одной модели; путь через подсистему циклом не считается. Признаки держатся ревью,
  линтер их не проверяет (`docs/adr/0025-model-types-in-common.md`). Направления не были
  нормированы, и `Common` уже звал срез своего контекста. Теперь `Common` MUST NOT ссылаться на
  срезы своего контекста (правило `common-slice`), контекст MUST NOT ссылаться на срезы чужого —
  только на его `Common` (правило `foreign-slice`), срез MUST NOT ссылаться на соседний срез своего
  контекста — общее переезжает в `Common`, операция двух инициаторов — свой usecase в каждом срезе
  (правило `sibling-slice`). Подсистема для контекста — такой же чужой: срез звал бы чужой срез
  через неё в обход `foreign-slice`, поэтому она MUST NOT ссылаться на срезы — только на `Common`
  (правило `subsystem-slice`); контекст ссылается на подсистему свободно. На любой срез ссылается
  только закрытый список сборки и точек входа: `MyAppWeb` и `Mix.Tasks.*` с вложенными;
  `MyApp.Application` и `MyApp.Projections` — сами модули; `MyApp.Codec`, `MyApp.PromEx`,
  `MyApp.Release` — с вложенными; прочий модуль вне `Domain`, включая строки таблицы namespaces и
  модуль с другим корнем в `lib/`, проверяется как подсистема. Задача оператора, общая для mix-таски
  и `bin/` (стартовая инициализация, наполнение стенда), MUST лежать в `MyApp.Release.<Name>`.
  Ссылка разрешается через `alias` (включая `alias A.{B, C}` и `as:`), `__MODULE__` и полное имя;
  нарушение ставится на строку вызова.

  У контекста не было точки входа: из чего он состоит, было видно только по дереву каталогов.
  Теперь каталог `lib/my_app/domain/<bc>/` MUST иметь модуль-оглавление `MyApp.Domain.<BC>` в
  `lib/my_app/domain/<bc>.ex` (правило `bc-index`); его `@moduledoc` SHOULD давать карту контекста —
  назначение, агрегаты, срезы, read-модели, компоненты, ссылки на другие контексты; содержание
  линтер не проверяет. Оглавление лежит на уровне `domain/`, поэтому модулем в корне контекста не
  считается («Модуль-оглавление»).

  Как править код потребителя: модуль переносится в файл по своему имени, второй верхнеуровневый
  модуль — в свой файл. Модуль в корне контекста переезжает в `Common` (без привязки к инициатору)
  или в срез своего инициатора. Нужное `Common` из среза переезжает в `Common`; ссылка на чужой срез
  заменяется ссылкой на `Common` того контекста. DSL из корня контекста делится: тип, который хранит
  агрегат, — в `Common`, механизм — в подсистему, а ключ `ns/0` — из агрегатов в реестр механизма.
  Компонент подсистемы, который ссылается на срез (зовёт его usecases, ставит его воркер),
  переезжает в срез своего инициатора, а в подсистеме остаётся часть без доменной логики; задача
  оператора верхнего уровня (`MyApp.QuickStart`) — в `MyApp.Release.QuickStart`. Рядом с каталогом
  каждого контекста заводится файл оглавления:

  ```elixir
  # было
  defmodule MyApp.Domain.<BC>.Errors do
  alias MyApp.Domain.Billing.Admin.Usecases   # из MyApp.Domain.Orders.*
  defmodule MyApp.QuickStart do

  # стало
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Errors do
  alias MyApp.Domain.Billing.Common
  defmodule MyApp.Release.QuickStart do

  # lib/my_app/domain/<bc>.ex
  defmodule MyApp.Domain.<BC> do
    @moduledoc "<назначение>; агрегаты, срезы, read-модели, компоненты, другие контексты."
  end
  ```

  Сознательное отступление — строка в `DEBT.md` и маркер в блоке комментариев прямо над `defmodule`;
  он гасит только названное правило (`module-path`, `common-slice`, `foreign-slice`,
  `sibling-slice`, `subsystem-slice`, `bc-index`, `bc-root`, `projection-layout`, `web-root`) и
  только в своём модуле (`bc-index` — в любом модуле каталога контекста: нарушение принадлежит
  каталогу), без ссылки на раздел `DEBT.md` не гасит ничего:

  ```elixir
  # было — lib/my_app/domain/<bc>/common/<aggregate>/repository.ex
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Repo do

  # стало — lib/my_app/domain/<bc>/common/<aggregate>/repo.ex, либо отступление на месте
  # boundary-lint: allow module-path — DEBT.md, «Файл не по имени модуля»
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Repo do
  ```

- **Read-модель — единица раскладки чтения: View, ReadRepo и проекция в одном каталоге, проекция на
  read-модель пишет свои таблицы сама** (`docs/rules/app/13-repos.md`, «Read-модель», «Проекции
  read-модели»). Чтение event-sourced агрегата было разнесено на три места — View и ReadRepo под
  агрегатом, `<Aggregate>.ReadRepo.Pg.Projector` под ReadRepo и одна проекция контекста в
  `common/projection.ex`, — read-модель через два агрегата лежала под одним из них, а подъём
  `version:` единственной проекции пересобирал все таблицы контекста. Своды расходились и в том, где
  лежат View и репозиторий: в `Common` или в срезе роли. Теперь read-модель лежит в каталоге
  `<bc>/<scope>/<read_model>/` (`<scope>` — `common` или срез) с `view.ex`, `read_repo*` и
  `projection.ex`; имя — по назначению, по умолчанию имя агрегата, и тогда каталог общий с ним;
  чтение state-stored агрегата из своей таблицы лежит в каталоге агрегата. Если строка read-модели —
  один агрегат, а поля других агрегатов в ней — копии, read-модель лежит у этого агрегата; своё имя
  и каталог — когда строка не равна агрегату. Join на таблицы чужой read-модели MAY только для
  read-моделей `Common`, своей вложенной read-only схемой `<ReadModel>.ReadRepo.Pg.Schema.<Other>`,
  а View, вложенная целиком, — ассоциацией на схему владельца и её `to_view`; граница, которой нужна
  свежая строка, ждёт и проекцию присоединённой таблицы; таблицу read-модели среза читает только сам
  срез. Read-модель среза, которая отличается только ACL-фильтром, — actor-ReadRepo в срезе поверх
  read-модели `Common`, без своей таблицы и проекции. Read-модель без таблицы (значение, собранное
  на чтении сворачиванием потоков) MAY читать write-репозитории; как любая read-модель, она только
  отдаёт данные, решение над ними принимает читающий. Проекция MUST быть одна на read-модель
  (`<ReadModel>.Projection`, `name:` SHOULD называть read-модель) и MUST писать свои таблицы сама;
  отдельный модуль записи MUST NOT. Обе нормы проверяет правило `projection-layout`
  `boundary_lint --consumer`: модуль с `use Core.Es.Projection` —
  `<BC>.<Part>.<ReadModel>.Projection` (или `ProjectionV<N>`), модуль `*.Projector` под `ReadRepo` —
  нарушение; проекция — ровно в каталоге read-модели. На время перехода на новую проекцию вторая
  лежит в том же каталоге (`AccountList.ProjectionV2` в примерах `docs/rules/22-projections.md`).
  Репозиторий записи и read-модель лежат в `Common`, в срез переезжают вместе со своим ACL-фильтром
  или своей формой. Кеш read-модели и его супервизор `<ReadRepo>.Supervisor` лежат в её каталоге
  (`docs/rules/app/16-caching.md`).

  Как править код потребителя: проекция контекста делится на проекции read-моделей, тела
  проекторов переезжают приватными функциями в свою проекцию, View и ReadRepo — к ней в каталог.
  Проекция под новым `name:` стартует с начала истории, поэтому переход идёт по «Новая проекция»,
  а строка чекпоинта прежней проекции удаляется по «Удаление» (`docs/rules/22-projections.md`).

  ```elixir
  # было — lib/my_app/domain/<bc>/common/projection.ex
  defmodule MyApp.Domain.<BC>.Common.Projection do
    use Core.Es.Projection,
      name: "<bc>",
      events: [Order.Event.Placed, Shipment.Event.Sent]

    @impl true
    def project(%Order.Event.Placed{} = event), do: Order.ReadRepo.Pg.Projector.placed(event)

    def project(%Shipment.Event.Sent{} = event), do: Order.ReadRepo.Pg.Projector.sent(event)
  end

  # стало — lib/my_app/domain/<bc>/common/order/projection.ex и common/backlog/projection.ex
  defmodule MyApp.Domain.<BC>.Common.Order.Projection do
    use Core.Es.Projection,
      name: "order",
      events: [Order.Event.Placed]

    @impl true
    def project(%Order.Event.Placed{} = event), do: insert_row(event)
  end

  defmodule MyApp.Domain.<BC>.Common.Backlog.Projection do
    use Core.Es.Projection,
      name: "backlog",
      events: [Order.Event.Placed, Shipment.Event.Sent]

    @impl true
    def project(%Order.Event.Placed{} = event), do: insert_row(event)

    def project(%Shipment.Event.Sent{} = event), do: mark_sent(event)
  end
  ```

- **Модуль usecases по usecase и нормы раскладки слоёв** (`docs/rules/app/10-architecture.md`,
  «Usecases», «Файлы `config/`»). На вопросы «куда класть X» свод не отвечал, а примеры README и
  свода библиотеки называли модули иначе, чем ярус потребителя. Теперь:
  - модуль usecases — `MyApp.Domain.<BC>.<Actor>.Usecases.<Usecase>`, по умолчанию имя агрегата;
    операция над несколькими агрегатами — запись в два агрегата и больше, ни один из которых не
    подчинён другому (подчинённость — по происхождению id; операция лежит в модуле агрегата, чей id
    пришёл командой), — SHOULD быть своим usecase со своим модулем и возвращать версию агрегата, чью
    проекцию ждёт граница, а не ложиться в модуль одного из них; хелпер чтения, общий для usecases
    среза, — `<Actor>.Usecases.<Aggregate>.Query`; usecase над агрегатами двух контекстов лежит в
    срезе контекста, который зависит от второго, и пишет второй через его `Common`;
  - таблица «файл `config/` → что в нём»: `config.exs` — `compile_env` и DI-подмены, `runtime.exs` —
    env и тумблеры, `test.exs` — тестовый overlay; секреты и env в `dev.exs` / `prod.exs` MUST NOT —
    оба файла исполняются на сборке и запекают значение в релиз;
  - Prim вложен в агрегат-владелец по имени, файл отдельный или тот же — MAY; значение без
    владельца MUST лежать в `<BC>.Common.<Value>` (`docs/rules/app/11-domain.md`, «Prim и Enum»);
  - web: поверхность `MyAppWeb.<Api>` с `<Version>.<Resource>`, спецификация — на версию
    (`<Api>.<Version>.ApiSpec`: `servers` и `info.version` одни на документ); общее для поверхностей
    (`FallbackController`, `ErrorMapper`, `Presenters`, `Plugs`, `Schemas`) — в корне `MyAppWeb`;
    вложенный ресурс — вложенный namespace (`docs/rules/app/15-web-api.md`, «Раскладка»). Корень
    `MyAppWeb` закрыт: поверхности (namespace хотя бы с одним `MyAppWeb.<Api>.V<N>.ApiSpec`) и
    модули таблицы, в которую добавлены `Endpoint`, `Router`, `Telemetry`, `ErrorJSON` (в
    `lib/my_app_web/error_json.ex`, не в `controllers/`), `Response` (конверт `Core.Web.Response`) и
    `Params` — разбор входа; `Params`, презентеры и плаги поднимаются по той же лестнице уровней,
    что `Schemas`, `FallbackController` и `ErrorMapper` MAY быть своими у поверхности.
    `MyAppWeb.Accepted` — ответ 202 после ожидания проекции, один на приложение (был
    `MyAppWeb.Helper.Projection`). `Helper` и другие имена без роли MUST NOT: модуль одной
    поверхности лежит в её namespace. Ресурс группы (`/security/roles`) —
    `<Api>.<Version>.<Group>.<Resource>`. Проверяется правилом `web-root` линтера — одно нарушение
    на namespace, с числом прочих модулей — `boundary_lint --consumer`;
  - тест модуля SHOULD лежать по пути модуля; архитектурный тест и ратчеты — в `test/my_app/`,
    `ConnCase` и `DataCase` — в `test/support/`, ратчет web-слоя — в `test/my_app_web/`
    (`docs/rules/app/19-testing.md`, «Раскладка `test/`»);
  - каталог ошибок, которые возвращает не агрегат, лежит у модуля-владельца (`<Owner>.Errors`), в
    подсистеме — `MyApp.<Subsystem>.Errors`, с несколькими владельцами — в `Common` ближайшего
    общего контекста (`<BC>.Common.Errors`) (`docs/rules/app/12-errors.md`, «Словарь `ns`»);
  - `IO.puts` разрешён задачам релиза `MyApp.Release.*`: Mix в релизе нет, исключение
    `Refactor.IoPuts` — на `lib/my_app/release.ex` и `lib/my_app/release/`; `Readability.Specs`
    снимается только с контроллеров, а не со всего web (`docs/rules/app/20-agreements.md`,
    «Настройки Credo»).

  Как править код потребителя: usecase над несколькими агрегатами переезжает в свой модуль usecases,
  общая схема web — в `Schemas` ближайшего общего уровня, разборщик входа из `MyAppWeb.Parse` — в
  `Params` своего ресурса или ближайшего общего уровня, `MyAppWeb.Helper.Projection` — в
  `MyAppWeb.Accepted`, прочий модуль из `MyAppWeb.Helper` — в namespace своей поверхности, `ApiSpec`
  — на уровень версии (`<Api>.V1.ApiSpec`), `ErrorJSON` — из `controllers/` в
  `lib/my_app_web/error_json.ex`, чтение env из `dev.exs` / `prod.exs` — в `runtime.exs`:

  ```elixir
  # было
  defmodule MyApp.Domain.<BC>.<Actor>.Usecases.Cart do
    def checkout(cart_id, context), do: ...
  end

  defmodule MyAppWeb.<Api>.V1.Schemas.Envelope do   # общая для поверхностей
  defmodule MyAppWeb.Parse.OrderFilter do
  defmodule MyAppWeb.Helper.Projection do

  # стало
  defmodule MyApp.Domain.<BC>.<Actor>.Usecases.Checkout do
    def run(cart_id, context), do: ...
  end

  defmodule MyAppWeb.Schemas.Envelope do
  defmodule MyAppWeb.<Api>.V1.Order.Params.Filter do
  defmodule MyAppWeb.Accepted do
  ```

- **Компонент и его корень `<Component>.Supervisor`: `Application` перечисляет корни плоско**
  (`docs/rules/app/17-otp-concurrency.md`, «Дерево процессов», «Компонент», «Наблюдение за
  процессами»). Процессы одного назначения протекали в `Application`: кеш и его инвалидатор стояли
  разными детьми, проверки старта компонента лежали в `start/2`, реестр наблюдаемых процессов
  повторно вычислял тумблер каждого компонента, а дерево подписчика с DLQ копировалось в каждый
  супервизор. Теперь компонент — процессы одного назначения: всё, что включается вместе, MUST жить
  под одним корнем `<Component>.Supervisor`, и корень сам владеет тумблером (`:ignore` и `info`),
  сборкой опций, проверками старта и `watch_list/0`, отфильтрованной тем же тумблером. В
  `Application` остаются `Core.Config.validate!()`, проверки разделяемой инфраструктуры,
  инициализация общего состояния без процессов (реестр в `:persistent_term` — не компонент, корень
  для неё был бы супервизором без детей; нужен процесс дерева — шаг-ребёнок с `:ignore` после него),
  сама инфраструктура, корни компонентов и готовые деревья Core с тумблером без своего корня
  (`Core.Es.Projection.Supervisor`, `<Aggregate>.Process`; список процессов и их опции собирает
  `MyApp.Processes`); `Oban` — разделяемая инфраструктура, модуль воркера `Oban.Worker` — не
  компонент и лежит в срезе того usecase, который ставит задачу. Компонент — процессы одного
  назначения, тумблер MAY; соединение с одним пользователем живёт в корне этого пользователя,
  тумблер разделяемой инфраструктуры — функция её владельца. Свой цикл `send_after` — только для
  локального состояния процесса, работа с данными — через планировщик. `strategy: :one_for_one`
  остаётся: порядок детей `Application` — только порядок старта, `rest_for_one` каскадом
  перезапускал бы всё после упавшего ребёнка. Часть компонента, без которой он работает в
  ослабленном режиме (инвалидатор кеша), MAY иметь подчинённый тумблер внутри корня. Процесс
  компонента отдельным ребёнком, проверка компонента в `start/2` и корень над корнями компонентов —
  MUST NOT. `watch_list/0` приложения — конкатенация списков компонентов и готовых деревьев плюс
  элементы разделяемой инфраструктуры (соединение с брокером, `Oban`), которые перечисляет сам
  провайдер `MyApp.PromEx.Workers`; вычислять тумблер компонента в реестре второй раз — MUST NOT.
  Компонент лежит в срезе своего инициатора (ссылается на срез), в подсистеме (на срезы не
  ссылается; туда же — техническое состояние без версии и событий: сессии, журнал прогонов) или в
  каталоге read-модели (кеш); в `Common` вне каталога read-модели — MUST NOT.
  `Core.Outbox.check_singleton!/1` и `Core.Outbox.validate_partition!/1` переехали из `start/2` в
  корень очереди `MyApp.Outbox.Supervisor`, ратчет приложения — на вызов оттуда. Решение и
  отвергнутые варианты — `docs/adr/0024-component-owns-its-subtree.md`.

  Как править код потребителя: процессы компонента и его проверки старта переезжают из
  `Application` в корень компонента, реестр наблюдаемых процессов склеивает `watch_list/0` корней,
  компонент из `Common` переезжает в срез своего инициатора или в подсистему:

  ```elixir
  # было
  def start(_type, _args) do
    Core.Config.validate!()
    Core.Outbox.check_singleton!(outbox_opts)

    children = [
      MyApp.DAO,
      {Cachex, name: <ReadRepo>.Cache},
      <ReadRepo>.Supervisor,
      MyApp.Outbox.Supervisor,
      MyApp.<Subsystem>.Supervisor
    ]
  end

  def watch_list do
    if Application.fetch_env!(:my_app, MyApp.<Subsystem>.Supervisor)[:enabled],
      do: [%{component: "<subsystem>", name: MyApp.<Subsystem>.Worker}],
      else: []
  end

  # стало — Cachex под <ReadRepo>.Supervisor, check_singleton! в start_link/1 корня очереди,
  # реестр без процессов — в start/2
  def start(_type, _args) do
    Core.Config.validate!()
    MyApp.<Subsystem>.Registry.load!()

    children = [MyApp.DAO, <ReadRepo>.Supervisor, MyApp.Outbox.Supervisor, MyApp.<Subsystem>.Supervisor]
  end

  def watch_list do
    [%{component: "mq_connection", name: MyApp.Mq.Connection}] ++
      <ReadRepo>.Supervisor.watch_list() ++
      MyApp.Outbox.Supervisor.watch_list() ++
      MyApp.<Subsystem>.Supervisor.watch_list()
  end
  ```

### Новое

- **Шаг с результатом в `bind`: `Result.and_then/2` принимает `:ok`** (`Core.Result`, `Core.Bind`).
  `bind` снимал лестницу только у bracket-шагов, а цепочку результатов свод отдавал `with`, и
  смешанная цепочка оставалась `with` внутри `Transact.run(DAO, fn -> … end)`. Теперь справа от
  `<-` стоит `Result.and_then(call)` — форма `result.try` из Gleam: `x <-` принимает `{:ok, x}`,
  `[] <-` — `:ok`, ошибка становится итогом блока. Для этого `and_then/2` на `:ok` вызывает
  нуль-арный колбэк (было `FunctionClauseError`), на `{:error, _}` пропускает колбэк любой из двух
  арностей; `:ok` с одноарным и `{:ok, v}` с нуль-арным колбэком — по-прежнему
  `FunctionClauseError`; `@spec` обеих клауз допускают колбэк с unit-результатом. `else` у `bind`
  нет: ошибка шага правится `Result.map_error/2` справа до `and_then`, ошибка блока —
  `bind do … end |> Result.map_error(…)` или `|> case do … end`. Запрет свода на цепочку
  результатов в `bind` снят, норма — `20-agreements.md`, «Вложенные колбэки: `bind`»; решение —
  `docs/adr/0026-bind-result-steps.md`.

  Как править код потребителя: править не нужно; смешанную цепочку MAY переписать —
  `Transact.run(DAO, fn -> with {:ok, s} <- get(…), {:ok, _} <- save(s, …) do :ok end end)` →
  `bind do [] <- Transact.run(DAO, _); s <- Result.and_then(get(…)); … end`.

- **Повтор метки в `watch:` и `readers:` больше не скрывает упавший процесс**
  (`Core.Workers.PromEx`, `Core.Mq.PromEx`). Метку процесса задаёт строка списка потребителя, и два
  элемента с одной меткой ничто не запрещало: `last_value` оставлял значение последнего, и живой
  процесс скрывал упавший. Теперь элементы с одной меткой (`component`, у reader'ов — пара
  `component` и `topic`) сводятся: `up` и `subscribed` — минимум, `message_queue_len` и `pending` —
  максимум, `memory`, `buffer_len` и `chunk_remaining` — сумма; повтор — `error` в лог один раз на
  набор повторов на ноде для каждого экземпляра плагина, независимо от порядка элементов в списке
  (`Core.PromEx.Labels`); процесс, умерший между `whereis` и `info`, даёт `up=0`. У reader'ов
  сводятся только живые: топик известен живому процессу. Метка MUST быть уникальна в склеенном
  списке (`app/17-otp-concurrency.md`, «Наблюдение за процессами»).

  Как править код потребителя: лог «PromEx: метка повторяется» называет метку и имена процессов —
  одну из меток переименовать; у дерева подписчиков — развести `component:`.

- **Дерево подписчиков брокера с DLQ — `Core.PubSub.MqSubscriberReliable.Supervisor`**
  (`docs/rules/14-events-outbox.md`, «Идемпотентность потребителей»). Порядок детей поддерева
  подписчиков — MUST свода (`app/17-otp-concurrency.md`, «Дерево процессов»), но держался он копией
  супервизора в каждом компоненте приложения, и копии расходились. Теперь дерево строит библиотека:
  `rest_for_one`, DLQ-writer (если задан), затем на каждый топик читатель и его подписчик с
  `subscribe: true`; handle читателя и DLQ-writer'а — их `name:`, дерево само передаёт их
  подписчику. `enabled: false` и `topics: []` — `:ignore` с `info`, как у
  `Core.Es.Projection.Supervisor`; `watch_list/1` принимает те же опции, что и старт. Метку
  `component` метрик строят обязательная строка `component:` дерева и топик подписчика
  (`mq_dlq_writer:<component>`, `mq_reader:<component>:<топик>`,
  `mq_subscriber:<component>:<топик>`), а не имя процесса: перенос модуля компонента между слоями не
  рвёт ряды метрик и заглушки по `component`; повтор топика в дереве, повтор имени процесса (оно —
  `id` ребёнка) и `:` в `component:` (разделитель метки) — `ArgumentError` до старта. `readers/1`
  отдаёт stream-читателей дерева для `readers:` плагина `Core.Mq.PromEx` с той же меткой, что у
  `mq_reader` в `watch_list/1`: список читателей больше не собирается вручную со своими метками.
  Config и env библиотека не читает.

  Как править код потребителя: собственный супервизор подписчиков заменяется деревом — теперь это
  MUST свода потребителя (`app/17-otp-concurrency.md`, «Дерево процессов»); опции собирает корень
  компонента, он же отдаёт их `watch_list/1` и `readers/1`, а `readers/0` приложения склеивает
  списки корней, как `watch_list/0` («Наблюдение за процессами»).

  ```elixir
  # было — порядок детей и связки опций в каждом компоненте свои
  children = [
    {Core.Mq.Stream.Writer, dlq_opts},
    {Core.Mq.Stream.Reader, reader_opts},
    {Core.PubSub.MqSubscriberReliable,
     subscriber_opts ++
       [reader_module: Core.Mq.Stream.Reader, reader: Reader, dlq_writer: Core.Mq.Stream.Writer,
        dlq_handle: Dlq, subscribe: true]}
  ]

  Supervisor.init(children, strategy: :rest_for_one)

  # стало
  {Core.PubSub.MqSubscriberReliable.Supervisor,
   enabled: true,
   component: "notify",
   dlq_writer: {Core.Mq.Stream.Writer, dlq_opts},
   topics: [[reader: {Core.Mq.Stream.Reader, reader_opts}, subscriber: subscriber_opts]]}

  # MyApp.PromEx.Mq
  def readers, do: MyApp.Notify.Supervisor.readers()
  ```

### Изменения контракта макросов

- **`use Core.Es.Projection`: событие вне семейства `<Aggregate>.Event` — `CompileError`.** Кодек
  события и агрегат `await/3` проекция находит по родителю модуля события. Событие из семейства с
  другим именем (`<Aggregate>.Events.<Name>` рядом с `<Aggregate>.Events.Codec`) собиралось, но
  clause `await/3` для его агрегата молча не создавалась, и ошибка всплывала `FunctionClauseError`
  в рантайме. Теперь сборка падает с текстом, называющим событие и форму
  `<Aggregate>.Event.<Name>` (`docs/rules/app/13-repos.md`, «Событие и команда»).

  Как править код потребителя: семейство событий переименовывается в `<Aggregate>.Event`, кодек —
  в `<Aggregate>.Event.Codec`, файлы — по раскладке:

  ```elixir
  # было
  use Core.Es.Projection,
    name: "accounts",
    events: [Account.Events.Opened]

  # стало
  use Core.Es.Projection,
    name: "accounts",
    events: [Account.Event.Opened]
  ```

## 0.5.0

### Ломающие изменения контракта

- **Событие и команда — каждое в своём файле** (`docs/rules/app/13-repos.md`, «Событие и
  команда»). Свод держал все события агрегата одним `event.ex` вложенными `defmodule`, а раскладку
  команд записывал неоднозначно (`{cmd,cmd/*.ex}`); на деле команды жили одним `cmd.ex` или прямо в
  модуле агрегата. Файл событий с нагрузками дорастал до сотен строк, а вложенность `Event` →
  `<Name>` → `Payload` прятала модуль: найти его по имени, не читая файл, было нельзя. Теперь
  событие (у агрегата любого вида) и команда MUST лежать в `event/<name>.ex` / `cmd/<name>.ex`,
  сколько бы их ни было; своя нагрузка события — вложенный `Payload` в том же файле. `event.ex` и
  `cmd.ex` — семейство: `@moduledoc`, `@type t` — объединение `t` членов — и помощники приложения
  над ним (`name/1`, `names/0`). Порога «одним файлом, пока маленький» нет — агрегат на границе
  переезжал бы туда и обратно. Имена модулей, wire-теги и кодек не меняются: правка — только
  перенос файлов, сборка кода на старой раскладке не ломается.

  Как править код потребителя: каждый вложенный `defmodule` из `event.ex` / `cmd.ex` (или `Cmd`
  из модуля агрегата) — в свой файл с полным именем модуля; алиасы, которые давала вложенность,
  прописать явно. У агрегата, где `Cmd` был вложен, добавить `alias <Aggregate>.Cmd`. Команде без
  `@type t` объявить его: `use Core.Es.Cmd` тип не даёт, а объединение в `cmd.ex` на него ссылается.

  ```elixir
  # было — <aggregate>/event.ex
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Event do
    defmodule Opened do
      defmodule Payload do ... end

      use Es.Event,
        aggregate_id: <Aggregate>.ID,
        by: MyApp.Domain.Users.Common.User.ID,
        payload: Payload
    end

    defmodule Closed do ... end

    @type t :: Opened.t() | Closed.t()
  end

  # стало — <aggregate>/event/opened.ex
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Event.Opened do
    alias MyApp.Domain.<BC>.Common.<Aggregate>

    defmodule Payload do ... end

    use Es.Event,
      aggregate_id: <Aggregate>.ID,
      by: MyApp.Domain.Users.Common.User.ID,
      payload: Payload
  end

  # стало — <aggregate>/event.ex
  defmodule MyApp.Domain.<BC>.Common.<Aggregate>.Event do
    @moduledoc "События агрегата."

    alias MyApp.Domain.<BC>.Common.<Aggregate>.Event.Closed
    alias MyApp.Domain.<BC>.Common.<Aggregate>.Event.Opened

    @type t :: Opened.t() | Closed.t()
  end
  ```

## 0.4.0

### Ломающие изменения контракта

- **`Result.map_error/2` и `Result.tap/2` принимают только три формы результата**
  (`Core.Result`). Обе функции заканчивались хвостовой клозой (`def map_error(ok, _fun), do: ok`,
  `def tap(other, _fun), do: other`), и любой терм проходил их насквозь: `map_error(:whatever, fun)`
  возвращал `:whatever`, `tap(%Foo{}, fun)` — `%Foo{}`. Спеки при этом описывали ровно
  `{:ok, a} | :ok | {:error, e}`, то есть рантайм расходился со спекой, а домен, который компилятор
  выводит из клоз, включал `term()`: неверный вызов проходил и сборку, и рантайм. Клозы развёрнуты
  в явные формы — правка приводит рантайм к уже написанной спеке (`20-agreements.md`, «Домен функции
  и инференс типов»: недопустимый ввод в заголовках не перечисляется). Вход вне трёх форм теперь
  даёт `FunctionClauseError`, а при известном компилятору типе аргумента — предупреждение инференса
  на call site, то есть падение сборки на `mix compile --warnings-as-errors`. Поведение на трёх
  формах, `@spec` и `@doc` не изменились; `tap(:ok, _)` по-прежнему эффекта не даёт.

  Как править код потребителя: `grep -rn "Result.map_error(\|Result.tap("` и привести вход к
  `{:ok, _}` / `:ok` / `{:error, _}`.

  ```elixir
  # было — голое значение проходило насквозь, ошибка не обогащалась и эффекта не было
  Result.map_error(user, &Error.wrap(outer, &1))
  Result.tap(user, &Logger.debug("user: id=#{&1.id}"))

  # стало — на вход подаётся результат
  Result.map_error(Result.ok(user), &Error.wrap(outer, &1))
  Result.tap(Result.ok(user), &Logger.debug("user: id=#{&1.id}"))
  ```

- **`Result.expect!/2` и `Option.expect!/2` удалены** (`Core.Result`, `Core.Option`). Обе поднимали
  голый текст вызывающего (`raise message`), то есть `%RuntimeError{}`: на причине `%Error{}`
  структура уничтожалась целиком — ни `ns`, ни `code`, ни `detail`, ни цепочки `parent` у того, кто
  ловит исключение, уже не было. `12-errors.md` требует на bang-границе `raise Exc, error`, и
  соседняя `Result.unwrap!/1` так и делает: `%Error{}` доезжает в поле `error` исключения `Exc`.
  Держать вторую bang-дверь, ведущую мимо `Exc`, незачем — полезный случай (свой текст поверх
  причины) собирается композицией `map_error/2` + `unwrap!/1`. Единственная bang-дверь
  `Core.Result` — теперь `unwrap!/1`; остальные функции обоих модулей поведения не меняют.

  Как править код потребителя: `grep -rn "Result.expect!(\|Option.expect!("`.

  ```elixir
  # было — текст вместо ошибки
  Result.expect!(res, "нет агрегата")
  Option.expect!(value, "нет значения")

  # стало — причина %Error{}: внешнее звено цепочки + Exc
  res |> Result.map_error(&Error.wrap(outer, &1)) |> Result.unwrap!()

  # стало — иная причина: свой текст на call site
  Result.unwrap_or_else(res, fn -> raise "нет агрегата" end)
  Option.unwrap_or_else(value, fn -> raise "нет значения" end)
  ```

- **Колбэк проверяется на арность на каждой клозе обоих модулей результата** (`Core.Result`,
  `Core.Option`). Guard стоял только там, где колбэк вызывается, и в разных функциях по-разному:
  `Result.or_else/2` и `Result.unwrap_or_else/2` проверяли арность на ветке `{:error, _}`,
  `Result.map/2`, `map_error/2`, `tap/2`, `map_or/3`, `map_or_else/3` и `and_then/2` — нигде, а у
  `Option.or_else/2` и `Option.unwrap_or_else/2` `is_function(fun, 0)` стоял только на клозе `nil`,
  и `nil` проваливался во вторую клозу (`def or_else(value, _fun), do: value`). Неверный колбэк
  проходил и сборку, и рантайм: `Option.or_else(nil, fn _ -> default end)` молча отдавал `nil`, не
  вызвав колбэк, `Result.or_else(:ok, fn _ -> … end)` — `:ok`, `Result.map({:error, :e}, fn -> … end)`
  — `{:error, :e}`, `Result.map_error(:ok, :not_a_function)` — `:ok`; отказ наступал, только если
  исполнение доходило до клозы с вызовом, и это был `BadArityError`, а не `FunctionClauseError`.
  Теперь guard арности стоит на каждой клозе каждой функции обоих модулей, принимающей колбэк:
  домен аргумента не зависит от формы результата на входе (`20-agreements.md`, «Домен функции и
  инференс типов»). Колбэк неверной арности и не-функция дают `FunctionClauseError`, а на call site
  с литеральным колбэком — предупреждение инференса, то есть падение сборки на
  `mix compile --warnings-as-errors`. Поведение на верном колбэке, `@spec` и `@doc` не изменились;
  норма — `11-domain.md`, «Result / Option».

  Как править код потребителя: `grep -rn "Result\.\(map\|map_error\|tap\|map_or\|map_or_else\)("`,
  `grep -rn "Result\.\(and_then\|or_else\|unwrap_or_else\)("`,
  `grep -rn "Option\.\(map\|or_else\|unwrap_or_else\)("` — арность колбэка должна совпадать со
  спекой: нуль-арный у `or_else/2` и `unwrap_or_else/2`, одноарный — у остальных.

  ```elixir
  # было — арность не та, вызов молча отдавал вход
  Option.or_else(value, fn _ -> default end)
  Result.or_else(res, fn _reason -> fallback end)
  Result.map(res, fn -> default end)

  # стало
  Option.or_else(value, fn -> default end)
  Result.or_else(res, fn -> fallback end)
  Result.map(res, fn value -> transform(value) end)
  ```

- **PromEx стартует раньше пула БД** (`docs/rules/app/17-otp-concurrency.md`, «Дерево процессов»).
  Свод ставил пул БД первым, а сбор метрик — вторым, вопреки требованию PromEx: `PromEx.Plugins.Ecto`
  слушает `[:ecto, :repo, :init]`, и Repo, поднятый раньше PromEx, эмитит событие в пустоту —
  метрики `repo.init.*` пусты, дашборд Ecto их не показывает. Самому PromEx БД на старте не нужна:
  опрос очереди `Core.Outbox.PromEx` идёт через `Core.PromEx.Safe` и до подъёма пула пропускает цикл
  с `warning`, а не роняет процесс.

  Как править код потребителя: в `MyApp.Application` поставить `MyApp.PromEx` первым ребёнком.

  ```elixir
  # было
  children = [MyApp.DAO, MyApp.PromEx, ...]

  # стало
  children = [MyApp.PromEx, MyApp.DAO, ...]
  ```

### Новое

- **Форма `If-Match` на чтении по версии выбирается проектом** (`app/15-web-api.md`,
  «Controller»). Свод требовал на чтении только `optional_version/2`: без заголовка — `:current`,
  то есть отсутствующий `If-Match` на GET неотличим от забытого. Теперь проект выбирает одну форму
  на все чтения по версии: SHOULD — `expected_version/2` (нет заголовка → 400 `:missing_param`,
  `*` → `:current`), MAY — `optional_version/2`. Рекомендована обязательная форма: `*` — видимое
  намерение читать текущее, как на команде, а клиент, всегда шлющий `If-Match`, при гонке получает
  412, а не чужую версию. Разные формы в разных экшенах одного API — MUST NOT. Выбор фиксируют код
  и `operation/2` (`required` и тип параметра). Код на `optional_version/2` остаётся в норме и не
  правится; переход на рекомендованную форму меняет контракт API для его клиентов.

  ```elixir
  # было — единственная допустимая форма чтения
  with {:ok, version} <- Params.optional_version(params), ...

  # стало — рекомендовано: заголовок обязателен, `*` → :current
  with {:ok, version} <- Params.expected_version(params), ...
  ```

- **Публичные типы результата — `Result.t/0,1,2`, `Result.unit/0,1`, `Option.t/0,1`**
  (`Core.Result`, `Core.Option`). Результат — сквозная форма библиотеки, но имени у неё не было:
  каждая спека расписывала тапл руками и по-своему, а модули, которым имя понадобилось, заводили
  его у себя (`Core.Validator.result`, `Core.Mutator.result`, функции-типы `Core.PubSub`).
  Базовая форма двухпараметрическая — `t(a, e) :: {:ok, a} | {:error, e}`; однопараметрическая
  `t(a) :: t(a, Error.t())` — сокращение на частый случай, `t()` — на случай, когда значение
  произвольно. Unit-результат CQS-команды — `unit(e) :: :ok | {:error, e}` и `unit()`.
  Опциональное значение — `Option.t(a) :: a | nil` и `Option.t()`. Однородно сузить причину до
  `%Error{}` нельзя: в библиотеке живут и `:none` (`Option.to_result/1`), и `{code, detail}`
  (`Core.Validator`), — поэтому reason остаётся параметром. Спеки обоих модулей переписаны на эти
  типы; поведение функций, деление интерфейса на unit и valued и форма возвратов не изменились,
  существующий код потребителя не правится. Норма записи — `11-domain.md`, «Result / Option».

  ```elixir
  # было — форма прописью в каждой спеке и в каждом локальном типе
  @spec get(Agg.ID.t(), Context.t()) :: {:ok, Agg.t()} | {:error, Error.t()}
  @type result :: :ok | {:error, {code(), detail()}}

  # стало — имя одно, параметр называет причину
  @spec get(Agg.ID.t(), Context.t()) :: Result.t(Agg.t())
  @type result :: Result.unit({code(), detail()})
  ```

## 0.3.4

### Новое

- **Множество ошибок — поле `errors` в `%Error{}` и конструктор `Error.many/1,2`**
  (`Core.Error`). `%Error{}` описывал один отказ и, через `parent`, линейную цепочку причин;
  «несколько независимых отказов сразу» (невалидные поля формы, провалившиеся элементы пачки)
  представления не имело, и каждое такое место обрывалось на первом. Добавлено поле
  `errors: [t()]` с дефолтом `[]` — независимое от `parent`: `parent` отвечает «почему»,
  `errors` — «что ещё не так». Контейнер собирают макросы `many/1` (module из `__CALLER__`)
  и `many/2`, симметрично `domain` / `app`, с compile-check литерального kwlist: обязательны
  `code:`, `ns:`, `message:`, `errors:`, опциональны `detail:`, `parent:`. `kind` опцией не
  принимается — выводится по слабейшему звену состава: хотя бы один элемент `:app` → контейнер
  `:app`. Инварианты состава — `ArgumentError`: пустой `errors:`, элемент не `%Error{}`, элемент
  с непустым `errors` (множество плоское). Контейнер не бывает причиной: `wrap/2` вторым
  аргументом и `parent:` любого конструктора его не принимают; обратное направление разрешено.
  Порядок входа сохраняется, дубли `{ns, code}` не схлопываются. `ns` и `code` — из словаря
  потребителя, общего кода библиотека не вводит. Решение о форме — ADR-0021. Существующие API
  формы `{:error, %Error{}}` не изменились, код потребителя не правится.

  Состав виден в печати и достаётся текстами: `Error.format_chain/1` печатает узел с непустым
  `errors` вместе с составом — `"outer (e1 | e2): root"`, рекурсивно по цепочке (у ошибки с
  пустым `errors` вывод прежний), а `Exc.message/1` на bang-границе берёт для контейнера
  `format_chain/1` вместо `to_string/1`. Новая `Error.messages/1` → `[String.t()]` отдаёт тексты
  для клиента: у контейнера — `to_string/1` каждого элемента в порядке состава, у обычной
  ошибки — `[to_string(error)]`. Обход причин множества не касается: `has?/2`, `find/2`,
  `chain/1`, `root/1`, `unwrap/1` и `Enumerable` читают только цепочку `parent` — `has?/2` по
  коду элемента даёт `false`, `Enum.count/1` считает цепочку.

  ```elixir
  # было — отказ на первом невалидном поле
  {:error, Error.domain(code: :invalid, ns: :form, message: "имя пусто")}

  # стало — все отказы сразу, контейнер ведёт себя как обычная ошибка
  {:error,
   Error.many(
     code: :invalid,
     ns: :form,
     message: "форма невалидна",
     errors: [blank_name, too_long_title]
   )}
  ```

- **Batch-проход, собирающий все провалы — `Result.traverse_all/2`** (`Core.Result`).
  `traverse/2` останавливает пачку на первом провале: какие ещё элементы плохи, вызывающий не
  узнаёт, и форма с пятью невалидными полями правится за пять запросов. `traverse_all/2` зовёт fun
  на каждом элементе и собирает все провалы — `{:ok, [b]} | {:error, [Error.t()]}`, порядок
  значений и порядок провалов — порядок входа. Голый список наружу не отдаётся: он заворачивается
  в `Error.many` в теле той же функции — `ns`, `code` и общий `message` знает только call site.
  `traverse/2` не изменилась, существующий код потребителя не правится.

  ```elixir
  def validate_rows(rows) do
    rows
    |> Result.traverse_all(&validate/1)
    |> Result.map_error(
      &Error.many(code: :invalid, ns: :form, message: "Форма невалидна", errors: &1)
    )
  end
  ```

- **Конверт ответа принимает список сообщений — `Core.Web.Response.error/2,3`.** Поле `messages`
  конверта — список, но собрать его можно было только одним элементом: второй аргумент требовал
  `String.t()`, и состав множества ошибок доезжал до клиента либо первой строкой, либо сборкой
  конверта руками мимо `error/2`. Теперь вторым аргументом MAY быть **непустой** список строк —
  он кладётся в `messages` как есть; строка по-прежнему заворачивается в один элемент. Пустой
  список — `FunctionClauseError`: ответ без сообщений собирать нечем. То же у билдера
  `use Core.Web.Response`. `Core.Web.ErrorMapper.map/2` не изменился: состав подставляет
  потребитель в fallback-контроллере через `Error.messages/1` и только там, где маппер вернул
  `:domain_error`; на 401 и 500 наружу идёт константа. Существующий код потребителя не правится.

  ```elixir
  # было — один текст, состав множества до клиента не доезжает
  json(conn, Response.error(code, message))

  # стало — состав как есть
  json(conn, Response.error(:domain_error, Error.messages(error)))
  ```

## 0.3.3

### Изменения контракта макросов

- **`outbox: :none` — агрегат, не публикующий события наружу** (`use Core.Repo.Pg.StateStored`,
  `use Core.Es.Aggregate.Repo.Pg`). Опция `outbox:` требовала модуль `<Aggregate>.Outbox`
  всегда, и агрегату, чьи события наружу не уезжают, приходилось заводить маппер с выдуманным
  топиком: записи копились в `outbox`, поллер их публиковал, читателя у топика не было. Теперь
  значением MAY быть `:none` — события пишутся в хранилище событий как раньше, записей outbox
  нет, семейство событий не сверяется. Опция осталась **обязательной**: пропуск ключа
  по-прежнему `CompileError`, иначе забытая опция выключала бы публикацию молча. Существующий
  код потребителя не правится.

  ```elixir
  # было — маппер ради обязательной опции
  defmodule Agg.Outbox do
    use Core.Es.Outbox, topic: "aggs", event: Agg.Event
  end

  use Core.Es.Aggregate.Repo.Pg,
    behaviour: Agg.Repo,
    aggregate: Agg,
    id: Agg.ID,
    errors: Agg.Errors,
    outbox: Agg.Outbox

  # стало — модуля нет
  use Core.Es.Aggregate.Repo.Pg,
    behaviour: Agg.Repo,
    aggregate: Agg,
    id: Agg.ID,
    errors: Agg.Errors,
    outbox: :none
  ```

## 0.3.2

### Новое

- **Конверт ответа API берёт сообщения при успехе и данные при ошибке** (`Core.Web.Response`).
  Формы конверта расходились: успех всегда уходил с `messages: []`, ошибка — без ключа `data`,
  и приложение, которому надо отдать предупреждение вместе с результатом или разбор отказа
  (поле, лимит, идентификатор) вместе с текстом, собирало map мимо конверта. Добавлены
  `success/2` (`data`, список сообщений) и `error/3` (`code`, текст, `data`) — в самом модуле и
  у билдера `use Core.Web.Response`. Сообщения принимаются **только списком**: строка даёт
  `FunctionClauseError`. Конверта «успех с сообщениями без `data`» нет — сообщения при успехе
  идут вместе с данными. Существующие `success/0`, `success/1`, `error/2` не изменились, код
  потребителя не правится.

  ```elixir
  # было — конверт собирался руками
  json(conn, Map.put(Response.success(data), :messages, ["часть записей пропущена"]))

  # стало
  json(conn, Response.success(data, ["часть записей пропущена"]))
  json(conn, Response.error(:domain_error, "нельзя", %{field: "name"}))
  ```

## 0.3.1

### Новое

- **Ссылка на компонент того же продукта разрешена** (`app/20-agreements.md`, «Ссылки на
  другие проекты»). Запрет был сплошным: приложение, разрезанное на компоненты
  (`my_app_back`, `my_app_front`, `my_app_proxy`, `my_app_docs`), не могло назвать соседа даже
  там, где контракт между ними и есть предмет документа. Теперь MUST NOT адресует только
  **чужие** проекты, а ссылка на компонент-сосед MAY — именем, namespace и путём внутри него,
  при условии, что компонент перечислен в `CONTEXT.md` в корне репозитория (имя, зона
  ответственности, репозиторий). Что правится у потребителя: завести в `CONTEXT.md` перечень
  компонентов — упоминание соседа, которого в перечне нет, остаётся дефектом текста, как
  раньше. Запрет обосновывать решение ссылкой на источник («так сделано в X») не ослаблен и
  для компонентов.

## 0.3.0

### Ломающие изменения контракта

- **Потребитель не ставит `await: :poll` сам — ветка неготовой read-модели проверяется
  `Core.Es.Projection.Test.with_rebuilding/2`.** Ветку ответа 202
  (`:projection_timeout` / `:projection_rebuilding`, `app/15-web-api.md`) приложение проверяло
  своим тестовым хелпером: переставляло отметку дерева на `:poll` своим `start_link`, правило
  env собственного таймаута ожидания и восстанавливало оба в `on_exit`. Плата — реальное время
  теста и таймаут приложения, настраиваемый только ради него. Теперь `19-testing.md`,
  «Проекции» запрещает потребителю ставить `:poll` любым способом, а `19-testing.md` яруса
  потребителя требует **одного** теста ветки на приложение через хелпер библиотеки; доводить
  тест до `:projection_timeout` — MUST NOT, ветка ответа та же. Живое дерево `:poll` остаётся
  только у тестов самого ожидания в библиотеке. Запрет — на ожидание, а не на значение опции:
  тест, который дерева не поднимает и `await/3` не зовёт, опции с `enabled: true` (и потому с
  `await: :poll`) собрать MAY — так проверяется ратчет состава `watch_list/0` под тумблерами.

  ```elixir
  # было — свой `:poll`, свой env, полный таймаут вызывающего
  Application.put_env(:my_app, MyAppWeb.Helper.Projection, await_timeout_ms: 50)
  opts = Keyword.put(MyApp.Projections.opts(), :await, :poll)
  :ignore = Core.Es.Projection.Supervisor.start_link(opts)
  on_exit(fn -> :ignore = Core.Es.Projection.Supervisor.start_link(MyApp.Projections.opts()) end)
  conn = patch(authed(ctx), "#{@path}/#{id}", body)

  # стало — исход мгновенный, отметку и строку чекпоинта возвращает хелпер
  conn =
    Core.Es.Projection.Test.with_rebuilding(MyApp.Domain.<BC>.Common.Projection, fn ->
      patch(authed(ctx), "#{@path}/#{id}", body)
    end)
  ```

- **`:version_mismatch` несёт источник отказа: `source: :expected | :storage` в detail.** Раньше
  detail сверки ожидаемой версии и detail отказа записи событий были одной формы
  (`%{aggregate_id, expected, actual}`, у state-stored сверки строки —
  `%{id, expected, actual: :stale}`), и снаружи исходы не различались. Теперь ключ есть у всех
  точек: `Core.Es.Store.append/5` ставит `:storage` (оба write-пути), сверка версии в
  `Core.Es.Aggregate.Repo.Pg` и в `Core.Repo.Pg` (`version_error/4`, `Ecto.StaleEntryError`,
  промах `DELETE`, список пар `get_many` / `exists_all?`) — `:expected`. Тип
  `t:Core.Es.Store.mismatch_detail/0` расширен, добавлен `t:Core.Es.Store.mismatch_source/0`.
  Правится код, который сравнивает detail целиком; компилятор этого не ловит — detail
  типизирован `term()`. Почему ключ в detail, а не новый код ошибки, —
  `docs/adr/0019-retry-by-write-refusal-source.md`.

  ```elixir
  # было
  assert error.detail == %{aggregate_id: dump(id), expected: 2, actual: 1}
  # стало
  assert error.detail == %{aggregate_id: dump(id), expected: 2, actual: 1, source: :expected}
  ```

- **`<Aggregate>.Process.execute` повторяет команду по источнику отказа, а не по ожидаемой
  версии.** Было: повтор только при `version: :current` и только на отказе `append`. Стало:
  повторяется отказ хранилища (`source: :storage`) при **любой** ожидаемой версии, включая явную
  `%Version{}` из `If-Match`, и в том числе пришедший из колбэка `fun.(events)` — например от
  записи в соседний поток; сверка ожидаемой версии (`source: :expected`) не повторяется никогда.
  Следствия для потребителя: корректный `If-Match` больше не получает 412 от конкурента по
  соседнему потоку, а колбэк обязан быть идемпотентным — при повторе он зовётся заново. Тексты
  логов повтора сменились на контекст «транзакция команды» (`type=` в них больше нет). Обоснование
  и цена — `docs/adr/0019-retry-by-write-refusal-source.md`.

- **Write-путь возвращает входной агрегат, а не строку из БД.** `Repo.Pg.insert/4` и `update/4`
  больше не декодируют записанную строку через `to_entity`: возвращается тот же агрегат, что
  пришёл на вход, и он же уходит эталоном в `Repo.Sc` регистрацией после commit — эталон стал
  делом того, кто пишет, а не call site. Смысл возврата теперь один на оба пути: состояние, от
  которого мутируют дальше. Удалены `Repo.Pg.write_insert/4` и `Repo.Pg.write_update/4` — без
  decode они дублировали `insert/4` и `update/4`; `Repo.Pg.StateStored` зовёт обычные методы, а
  агрегат с очищенными `events` собирает **до** записи строки. Мотивация и отвергнутые варианты —
  `docs/adr/0001-write-path-returns-input-aggregate.md`.

- **Интерфейс фасада Codec сведён к `dump/1`, `load/2` и `load!/2`.** Удалены `prim/0`,
  `dump_raw/2`, `dump_raw_as/2`, `load/1`, `load!/1`, `dump_tagged/1`, `load_tagged/2`,
  `load_tagged!/2`: в фасад проникли частности View (raw-путь) и событий (самотегированный
  wire), и он перестал быть тем, чем задумывался. Осталась одна ось диспетчеризации — модуль.
  Prim-профиль (`use Core.Codec`) симметрично лишился `dump_raw/2` и `dump_raw_as/2`.
- **Полиморфный wire грузится через модуль-семейство.** У плагина появилась опция `union:`;
  фасад заводит на этот модуль клоузу `load/2`, а какой тип лежит в данных — решает сам плагин:
  `InCodec.load(<Aggregate>.Event, data)` вместо `InCodec.load(data)`. Реестра тегов у фасада
  больше нет, и требование глобальной уникальности тега снято — тег уникален внутри своего
  кодека. Квалифицированные имена (`order.created`) остаются конвенцией: тег виден в
  брокере и в event store рядом с чужими.
- **`use Core.Codec.Facade` сужает результат плагина и фолбэк `dump/1`.** Клоуза плагина отдавала
  его результат как есть, и `load/2` / `load!/2` фасада выводились как `dynamic()`: опечатка в поле
  события из `InCodec.load(Agg.Event, data)` или в поле его нагрузки падала `KeyError` при
  исполнении, clause `:ok ->` по результату молча не срабатывала, а команда в `InCodec.dump/1` падала
  `ArgumentError` «нет codec-плагина». Теперь клоуза плагина сужает результат паттерном по его
  типам: `load(Mod, data)` — `{:ok, %Mod{}} | {:error, _}`, `load(<Aggregate>.Event, data)` —
  объединение событий кодека, событие — ещё и по нагрузке (`%Event.X{payload: %Payload{}}` либо
  `payload: nil`); `load!/2` получил те же клоузы и делает `raise Core.Exc` сам. Фолбэк `dump/1`
  принимает только struct с полем `value` (`Core.Guard.is_prim/1`): struct без плагина и без
  `value` — предупреждение при сборке, при исполнении — `FunctionClauseError` вместо
  `ArgumentError`; struct с `value`, который не Prim, — по-прежнему `ArgumentError`. Исходы
  корректных вызовов прежние, фолбэк `load/2` по атому не сужен. Плагин, чей `load/3` нарушает
  контракт — отдаёт не struct запрошенного типа или, у `load!/2`, ошибку не `%Core.Error{}`, —
  падает `CaseClauseError`. Правится вызов, а не предупреждение.

  ```elixir
  # было — собиралось и падало KeyError при исполнении;
  # стало — warning: unknown key .aggregat_id in expression
  {:ok, event} = InCodec.load(Account.Event, data)
  event.aggregat_id

  # было — собиралось и падало ArgumentError «нет codec-плагина»;
  # стало — warning: incompatible types given to MyApp.Codec.Internal.dump/1
  InCodec.dump(%Account.Cmd.Open{name: name, by: by, at: at})
  ```
- **`Core.Codec.Plugin`: `types:` вместо `tags:`, `union:` вместо `tagged:`.** Механизм
  `tagged: true` / `dump_tagged` / `load_tagged` удалён целиком. `types:` стала обязательной;
  `union:` требует `loadable: true`. Генерация `type/1`, `types/0`, `mod_by_tag/1`,
  `__codec_tags__/0`, `__codec_tagged__/0`, `fetch_type/1` из плагина ушла — `type/1`, `types/0`
  и `mod_by_tag/1` теперь генерирует `Core.Es.Event.Codec` (контракт
  `<Aggregate>.Event.name/1` и `names/0` не изменился).
- **`Core.Es.Event.Codec`: колбэки вместо приватных клоуз, опции `event:` + `type:` + `tags:`.**
  `dump_payload/2` и `load_payload/3` стали callback'ами behaviour (`@impl true`, `def`, не
  `defp`), и `load_payload` возвращает `%Payload{}`, а не собранное событие: конверт разбирает
  и событие собирает билдер. Аргумент `envelope` и хелперы `event/2` / `event/3` пропали вместе
  с модулем `Core.Es.Event.Codec.Helper`. События без нагрузки клоуз не требуют вовсе. Опции
  `aggregate_id:` и `by:` сняты — билдер выводит их из самих событий; разные Prim у событий
  одного кодека — `CompileError`. Неизвестный тег теперь `:unknown_event_type` (`ns: :es`,
  модуль — кодек агрегата) вместо `:unknown_tagged_type` фасада. Clause `:unknown_event_type` в
  каталогах `<Aggregate>.Errors` больше не вызывается — ошибку строит кодек.

  Колбэки нагрузки проверяет сборка кодека: `use Core.Es.Event.Codec` генерирует на каждое событие
  с нагрузкой функции-проверки (`Core.Es.Check`) — литеральный вызов
  `dump_payload(%Event.Mod{payload: %Payload{}} = event, codec)` и сопоставление результата
  `load_payload(Event.Mod, wire, codec)` с `{:ok, %Payload{}}` (у модуля нагрузки, общего у
  нескольких событий, — clause функции на каждое событие). Нет clause `dump_payload/2` или
  `load_payload/3` для события с нагрузкой, `load_payload/3` отдаёт нагрузку другого события —
  литералом или через `Payload.new` — предупреждение на строке `use`, и имя функции в нём
  называет нарушенное утверждение. Прежде пропущенная clause падала `FunctionClauseError` при
  записи или чтении события, а нагрузка другого события — в `Event.Mod.new/6` при чтении. Clause
  `{:error, _}` сгенерирована с `generated: true`: у `load_payload/3`, который никогда не
  ошибается, ложного предупреждения нет. Кодек без событий с нагрузкой проверок нагрузки не
  получает. Код потребителя не меняется: сборка с `--warnings-as-errors` падает там, где колбэки
  нагрузки были неверны всегда, — правится кодек.

  ```text
  # было — при записи события
  ** (FunctionClauseError) no function clause matching in MyApp.Domain.<BC>.Common.Account.Event.Codec.dump_payload/2

  # стало — предупреждение при сборке
  warning: incompatible types given to dump_payload/2:
  └─ lib/my_app/domain/<bc>/common/account/event/codec.ex:9: MyApp.Domain.<BC>.Common.Account.Event.Codec."dump_payload/2 принимает MyApp.Domain.<BC>.Common.Account.Event.Renamed"/2

  warning: the following clause will never match:
      {:ok, %MyApp.Domain.<BC>.Common.Account.Event.Renamed.Payload{}} ->
  └─ lib/my_app/domain/<bc>/common/account/event/codec.ex:9: MyApp.Domain.<BC>.Common.Account.Event.Codec."load_payload/3 отдаёт нагрузку MyApp.Domain.<BC>.Common.Account.Event.Renamed.Payload"/3
  ```
- **`Core.Es.Outbox.Envelope` удалён** (был добавлен в этом же невыпущенном цикле): обе стороны
  формата конверта живут в `Core.Es.Event.Codec`. Наружу отдаётся только пара `to_fields/1` /
  `from_fields/1` — для транспорта, который хранит поля события врозь. Оттуда же `Es.Outbox`
  берёт ключ, имя и заголовки записи, поэтому у его опции `event:` снято требование `name/1`.
- **`Core.Outbox.Name`** принимает тот же набор символов, что `Topic` (`[a-zA-Z0-9._-]`): имя
  сообщения — это wire-тег события, а он квалифицирован. Расширение множества значений,
  старые имена проходят.
- **`Core.Config.validate!/0`** проверяет у фасада `dump/1`, `load/2` и `load!/2` (было
  `dump/1`, `load/2`, `prim/0`).

  Форма конверта события и колонки outbox не изменились — данные этих правок мигрировать не нужно
  (перенос таблиц событий — пункт «State-stored агрегат пишет события в общую таблицу»). Миграция
  кода потребителя:

  ```elixir
  # кодек событий: было
  use Es.Event.Codec,
    tags: @tag_by_mod, event: User.Event, aggregate_id: User.ID, by: User.ID, errors: User.Errors

  defp dump_payload(%Event.Blocked{}, _codec), do: nil
  defp load_payload(Event.Blocked, nil, envelope, _), do: {:ok, event(Event.Blocked, envelope)}

  defp load_payload(Event.Created, payload, envelope, codec) do
    with {:ok, login} <- load_optional(field(payload, :login), User.Login, codec) do
      {:ok, event(Event.Created, Event.Created.Payload.new(login), envelope)}
    end
  end

  # стало — события без нагрузки не упоминаются вовсе
  use Es.Event.Codec,
    event: User.Event,
    type: "user",
    tags: @tag_by_mod

  @impl true
  def load_payload(Event.Created, payload, codec) do
    with {:ok, login} <- load_optional(field(payload, :login), User.Login, codec) do
      {:ok, Event.Created.Payload.new(login)}
    end
  end

  # чтение события: было → стало
  InCodec.load(data)                    → InCodec.load(User.Event, data)
  InCodec.load!(data)                   → InCodec.load!(User.Event, data)

  # read-модели, написанные руками: было → стало
  codec.dump_raw(:uuid, view.node_id)   → dump_raw(Object.NodeID, view.node_id, codec)
  dump_raw_optional(v, :datetime, codec) → dump_raw(Agg.ClosedAt, v, codec)
  ```

  Golden-фикстура грузится целиком через семейство — `InCodec.load(<Aggregate>.Event, fixture)`;
  свой `EventCompatCase` потребителя заменяет `Core.Es.EventCompatCase` (раздел «Новое»).
- **State-stored агрегат пишет события в общую таблицу `es_events`; триплет
  `Core.Es.Event.Repo{,.Pg,.Pg.Schema}` удалён.** Своя таблица событий на агрегат оставляла
  state-stored агрегат без глобальной позиции и отдельно от хранилища event-sourced; общая таблица
  (`docs/adr/0008-shared-event-table-xid8-position.md`) снимает и то и другое, а модули событий на
  агрегат (`<Agg>.Event.Repo{,.Pg,.Pg.Schema}`) становятся не нужны. События пишет
  `Core.Es.Store.append` в прежнем порядке записи (builder — `Core.Repo.Pg.StateStored`, раздел
  «Изменения контракта макросов»). Что правится у потребителя:
  - **Выпуск с остановкой записи state-stored агрегатов.** Ноды старого кода останавливаются до
    миграций: перенос без простоя (триггер на старых таблицах) не годится — транзакция старой ноды
    получает `xid` меньше копии. Миграции 1 и 2 накатываются одним `mix ecto.migrate` до старта
    нового кода, миграция 3 — после проверки перенесённого.
  - **Миграция 1** — таблица `es_events`: делегирование `Core.Es.Migration` (пример — пункт
    «Хранилище событий» в разделе «Новое»).
  - **Миграция 2** — копия истории по каждой старой таблице без преобразования тегов и нагрузки:
    старые формы читает апкаст кодека (`upcasts:`). `ORDER BY aggregate_id, aggregate_version`
    выдаёт номера позиции по возрастанию версий потока. Колонка тега старой таблицы — `type`, а тип
    агрегата — литерал `type:` кодека событий в колонке `aggregate_type`:

    ```elixir
    defmodule MyApp.Repo.Migrations.CopyStateStoredEvents do
      use Ecto.Migration

      def up do
        # 'role' — `type:` у `Role.Event.Codec`; `type` старой таблицы — wire-тег события
        execute("""
        INSERT INTO es_events
          (aggregate_type, aggregate_id, aggregate_version, event_id, tag, payload, by_id, at)
        SELECT 'role', aggregate_id, aggregate_version, id, type, payload, by_id, at
        FROM role_events
        ORDER BY aggregate_id, aggregate_version
        """)

        # … так же для каждой таблицы событий state-stored агрегата
      end

      def down do
        execute("DELETE FROM es_events WHERE aggregate_type IN ('role')")
      end
    end
    ```

  - **Миграция 3** — `drop table(:role_events)` по каждой старой таблице, после сверки числа
    событий: `SELECT count(*) FROM role_events` против
    `SELECT count(*) FROM es_events WHERE aggregate_type = 'role'`.
  - **Удалены** `Core.Es.Event.Repo`, `Core.Es.Event.Repo.Pg`, `Core.Es.Event.Repo.Pg.Schema`, а с
    ними у потребителя — `<Agg>.Event.Repo{,.Pg,.Pg.Schema}` и их тесты. Ключ подмены
    `config :my_app, <Agg>.Event.Repo, <Impl>` из app-env удалить: хранилище событий — модуль
    библиотеки, подменять можно только `<Agg>.Repo`.
  - **Чтение потока.** `@event_repo.page_by_aggregate(id, limit, offset, context)` →
    `@repo.page_stream(id, limit, offset, context)` write-репозитория агрегата (генерирует
    `use Core.Repo.Pg.StateStored`), `count_by_aggregate` → `count` той же страницы.
    `page_stream` доступ не проверяет и `:not_found` не отдаёт, поэтому usecase обязан проверить
    права и существование агрегата до чтения — `ReadRepo.get(id, :current, context)`
    (`13-repos.md`, «Страница потока»). В тестах
    `{:ok, events} = @event_repo.list_by_aggregate(id, context)` →
    `events = Core.Es.Store.Test.events!(Agg.Event.Codec, id)`.
  - **`:version_mismatch` записи событий.** Код — тот же, из `errors:`; модуль ошибки —
    `behaviour:` write-репозитория вместо `<Agg>.Event.Repo`; detail `%{aggregate_id, versions}` →
    `%{aggregate_id, expected, actual}` (`expected` — первая версия потока в пачке, `actual` —
    наибольшая версия потока). Новый источник — страж `xid`: отказ бывает и без занятой версии,
    если транзакция получила `xid` раньше commit конкурента по тому же потоку. Реакция та же —
    повтор usecase; хелпера повтора нет.
  - **Запись событий.** Опции запроса (`:prefix`, `:timeout`) к записи событий больше не
    применяются: `Core.Es.Store.append` пишет в транзакции `DAO` вызывающего. Событие, которое
    фасад знает, но которого нет в `tags:` кодека (событие чужого агрегата), — `FunctionClauseError`
    на записи, а не строка в чужой таблице событий.
  - **Больше не нужны** Ecto-тип jsonb для `payload_type:` и Ecto-схема пользователей для
    `by_schema:`; FK `by_id` на таблицу пользователей в `es_events` нет.
- **Тип версии переехал в `Core.Version`.** `Core.Repo.version()` удалён — вместо него
  `Core.Version.expected()` (`%Version{} | :current`). Тип версии принадлежит `Version`,
  а не модулю репозитория; в `@spec` потребителя замена механическая.
- **`Core.Context.fetch/2` и `Context.Accessor.fetch/1` удалены.** Словарь чтения контекста —
  `exists?` / `find` / `get` / `get!` (`20-agreements.md`). Сохранённый `nil` по-прежнему
  отличим от отсутствующего ключа: `exists?/2` плюс `get/2` (тот отдаёт `{:ok, nil}`).
- **`Core.Repo.Sc.fetch/3` → `Core.Repo.Sc.find/3`.** Контракт `struct() | nil` — это `find`;
  под именем `fetch` в библиотеке оставалось два разных контракта.
- **`insert` / `update` / `save` больше не возвращают `{:error, Ecto.Changeset.t()}`.**
  Незамапленный DB-constraint и любой другой провал `changeset/2` — дыра в декларации
  `constraint_errors:` или в `to_model`, то есть ошибка программиста: теперь наружу уходит
  `%Error{kind: :app, ns: :repo, code: :write_failed}` с `detail: %{schema:, errors:}`
  (`Core.Repo.Pg.changeset_errors/1`). Контракт `errors:` потребителя не меняется — ошибку
  строит сам `Repo.Pg`. В `FallbackController` потребителя clause `{:error, %Ecto.Changeset{}}`
  надо удалить: ситуация приходит веткой `%Error{kind: :app}` (500 + лог), а не 400.
- **`Core.Error`: контракт конструирования и `has?/2` ужесточён.** Нарушение контракта перестало
  маскироваться под нормальный результат:
  - `%Error{}` требует `message` при прямом конструировании структурой (`@enforce_keys`); для
    `:app` допустим `nil`, но ключ обязан быть указан. Фабрики `Error.domain/1|2` и
    `Error.app/1|2` не затронуты.
  - `parent:` не `%Error{}` и не `nil` → `FunctionClauseError` вместо `ArgumentError` — как у
    `wrap/2`; `rescue ArgumentError` вокруг конструирования надо снять.
  - `Error.has?(err, [])` → `FunctionClauseError` вместо `true`: пустой критерий совпадал с
    любой ошибкой. Элемент критерия не keyword-парой → `ArgumentError`.
  - Дублирующийся ключ в литеральных attrs → `CompileError`; лишний ключ в динамическом attrs
    (переменная) → `ArgumentError` вместо молчаливого игнора.
  - `message: ""` больше не печатается пустотой: `String.Chars` и `format_chain/1` отдают
    fallback `"ns/code"`, как при `message: nil`.
- **`Core.Web.ErrorMapper` берёт текст через `String.Chars`, а не `error.message`.** Ошибка без
  текста (у `:app` `message` опционален) отдавала клиенту `null` в поле сообщения при 412 и 403,
  нарушая собственный `@type result` (`String.t()`); теперь в ответ уходит fallback `"ns/code"`.
  Затронуты клозы `:version_mismatch`, `:access_denied` и `kind: :domain`. `Core.Prim.wrap_parent`
  перестал дублировать то же правило своим `parent.message || "ns/code"`.
- **`Core.Context`: ключ — атом.** `@type key` сужен с `term()` до `atom()`, guard стоит на каждой
  функции: словарь ключей закрыт кодом (`Context.Accessor`, `Repo.Sc`), а не приходит извне.
  `Context.new/1` принимает только plain map — struct контекстом больше не притворится.
- **`inspect(%Context{})` печатает только ключи** — `#Context<keys: [...]>`. Контекст лежит в state
  OTP-процессов (`Outbox.Poller`, `Outbox.Cleaner`) и целиком уходит в crash-репорты, а его
  значения — текущий пользователь и прочие чувствительные данные (`12-errors.md`).
- **Функции `Context.Accessor` требуют `%Context{}`.** Сгенерированные `exists?/1`, `find/1`,
  `get/1`, `get!/1`, `put/2`, `delete/1` матчат struct в заголовке: чужой аргумент даёт
  `FunctionClauseError` на месте вызова, а не ошибку ключа внутри `Context`.
- **`Core.Repo.Sc.clear/1` и `delete/1` возвращают `%Context{}`, а не `:ok`.** Обе снимают ключ
  таблицы с контекста, и дальше работать нужно с возвращённым: жизненный цикл
  `init/1` → `clear/1` → `delete/1` стал однородным. Обращение по уже удалённой таблице (старая
  копия контекста) — no-op: `put/2` и `find/3` молчат, `clear/1` отдаёт контекст без мёртвого
  ключа, вместо `ArgumentError` из ETS.
- **`Core.Guard.is_error/1` удалён** — обёртка над `is_struct(value, Core.Error)`, а тривиальные
  Kernel-guards свод оборачивать запрещает (`20-agreements.md`). Замена — `is(err, Error)` из того
  же `Core.Guard` либо прямой `is_struct/2`.
- **`Core.Guard.in_enum/3`: дубль в subset — `CompileError`** (принимался молча). Compile-time
  хелперы `expand_mod!/2`, `enum_values!/2`, `literal_atom_list!/2` и `validate_subset!/4` стали
  приватными: это внутренности макросов, а не API.
- **`Core.Prim.String` обязан иметь верхнюю границу.** Без `max_len:` и без `sec_max_len:` —
  `CompileError`: примитив без границы принимает ввод любого размера, а по `min_len:` / `re:`
  вывести её не из чего. Сама отсечка переехала из `mutate` в `cast` (до `String.valid?/1`),
  поэтому её код ошибки теперь `:invalid_string`, а не `:invalid_value`.
- **`Prim.Integer` и `Prim.Decimal` ограничивают строковый ввод по байтам.** `Integer.parse/1` и
  `Decimal.new/1` обходят ввод целиком (у `Prim.Integer` ~2 млн цифр дают `SystemLimitError` мимо
  контракта `new/1`), а `min:` / `max:` проверяются уже после разбора и от его цены не защищают.
  Граница — новая опция `sec_max_len:`; default выводится из `max:` (плюс `scale:` у Decimal),
  без `max:` — 40 байт у Integer и 64 у Decimal. Ввод длиннее — доменная ошибка
  `:invalid_integer` / `:invalid_decimal`. Явная `sec_max_len:`, в которую не влезает собственный
  `max:`, — `CompileError`. Уже разобранный ввод (`integer()`, `%Decimal{}`) границей не ограничен.
- **`__domain_type_opts__/0` строкового Prim больше не содержит `trim:` и `sec_max_len:`.** Опции
  обработки переехали в новый `pipeline_opts:` (их получают cast/mutate-шаги), а `type_opts:`
  остался контрактом типа — `min_len:` / `max_len:` / `re:`; его читает `Codec.coerce/2`
  на read-пути.
- **`Prim.Compose`: `sensitive: false` поверх чувствительной базы — `CompileError`.** Наследование
  осталось, запрещено только понижение: без флага композит отдал бы raw базы в свой `Error.detail`
  целым — база успевает защитить лишь собственный `detail` внутри `parent`.
- **Read-путь дампит plain-kind Prim профилем кодека, а не «как есть».** `Core.Codec.coerce/2`
  оборачивает значение `:string` / `:integer`-Prim в его struct (приводить там нечего) и отдаёт
  в обычный `codec.dump/1`, поэтому переопределение `dump/1` / `dump_kind/2` в профиле действует
  и на read-пути: `Core.View` с полем `prim:`, `Codec.Redump` и `Codec.Helper.dump_raw/3` раньше
  проносили такое значение мимо профиля, и wire-формы путей расходились. Цена — требование к
  профилю: переопределение plain-kind MUST быть идемпотентным, потому что на read-пути оно ложится
  на значение, уже прошедшее dump профиля записи, а нормализовать его нечем (у форматируемых kind
  эту роль играет `cast` в `coerce/2`).
- **`Core.Codec.Redump.validate!/1` отвергает спеку, которую нечем исполнить.** `{:prim, Mod}` с
  kind вне `Core.Codec.coercible_kinds/0` (кастомный) и с `sensitive: true`-Prim — `ArgumentError`
  на месте объявления: неприводимое поле переводить нечем, а чувствительному значению не место
  на read-пути.
- **`Core.Codec.Helper.load_optional/3` принимает Prim-модуль первым аргументом** —
  `load_optional(Mod, value, codec)` вместо `load_optional(value, Mod, codec)`. Порядок стал общим
  у `load_optional/3`, `load_many/3`, `dump_raw/3` и `codec.load/2`. Арность не изменилась, поэтому
  перестановку компилятор не поймает: `nil`-значение уйдёт в `codec.load(nil, Mod)`, остальное —
  `FunctionClauseError`. Правка в плагинах кодеков механическая.
- **Плагину кодека требуется `dump/2`.** Отсутствие — `CompileError` на самом плагине: фасад уже
  завёл клозу на каждый его тип, и раньше она падала `UndefinedFunctionError` на первом дампе.
- **`Core.Codec.Facade.build_type_map!/1` → `validate_mods!/1`** (`:ok` вместо реестра). Фасад
  диспетчеризуется клозами на модуль, реестр никто не читал — от функции оставалась одна проверка
  уникальности модуля между плагинами. Заодно модуль-не-плагин отличается от несобранного
  (`Code.ensure_compiled!`), а `prim:` проверяется на экспорт `dump/1`, `load/2` и `load!/2`.
- **`Mq.Stream.Credentials` больше не зависает в `inspect/1`.** `defimpl Inspect` подставлял
  `"***"` в ту же структуру и снова звал `Inspect.Algebra.to_doc/2` — рекурсия без выхода: любой
  `inspect` (crash-дамп супервизора с аргументами ребёнка, `Logger` со state, `IO.inspect`) вешал
  процесс намертво. Стало `@derive {Inspect, except: [:password]}`:
  `#Core.Mq.Stream.Credentials<host: "…", port: 5552, vhost: "/", username: "…", ...>`. Код
  потребителя не правится.
- **`Mq.Stream.Reader` дропает запись, чей `topic` в конверте не совпадает с подпиской.** Топик
  в конверте пишет продюсер, а позицию записи в потоке задаёт подписка: чужая запись уходила в
  handler как своя. Стало — `warning` и `decode_drop`, как у нечитаемой записи: адаптер не отдаёт
  наверх то, чью принадлежность не может подтвердить. `warning` пишется один раз на подписку:
  чужой топик — состояние мисконфигурации, и запись о каждой записи залила бы лог со скоростью
  чтения.
- **`decode_drop` чанка с sub-entry batching считается в entries, а не в records**, и такой чанк
  теперь эмитит `deliver`. Числитель и знаменатель drop-rate (`mq.decode_drop.total` /
  `mq.deliver.entries.total`) были в разных единицах, а дропнутый чанк вообще не попадал в
  знаменатель. Число потерянных записей осталось в тексте `error`-лога; дашборд с делением этих
  метрик становится верным сам.
- **`Mq.Stream.Codec` не кладёт разбираемую запись в `Error.detail`.** Было тело чужого сообщения
  целиком — объём не ограничен, содержимое библиотеке неизвестно, а `detail` уходит в лог
  потребителя. Стало: `{:redacted, byte_size}` для binary, `:redacted` для остального,
  `%{position, token}` для `Jason.DecodeError`. Коды ошибок не изменились; код потребителя,
  разбиравший `detail` этих ошибок, читать в нём больше нечего.
- **`Mq.Stream.Writer`: `:confirm_timeout_ms` — дедлайн на пачку, а не на топик; producer
  неподтверждённого топика снимается.** Таймаут отсчитывался заново для каждого топика, поэтому
  пачка из N топиков ждала до N × timeout и переживала `:shutdown` и writer'а, и вызывающего
  поллера — супервизор добивал обоих посреди подтверждения. Кеш producer'а после неподтверждения
  оставался с локальным `sequence` впереди брокерского, и сверка не сходилась, пока в топик не
  пойдёт новый трафик; теперь producer снимается и в кеше, и в брокере, а следующая пачка
  объявляет его заново и перечитывает sequence. Снимается он **только** по таймауту: оборванное
  соединение чистит кеш веткой `:DOWN`, и снимать producer ещё и там значило бы пересоздавать
  его на каждой пачке, пока брокер недоступен. Сам кеш ограничен опцией `max_producers`
  (default 256) — при переполнении вытесняется топик, в который дольше всех не публиковали.
  Вытеснение идёт на границе пачки: внутри неё кеш только растёт, иначе при тесном лимите
  оно сняло бы producer топика, публикацию в который эта же пачка ещё подтверждает.
- **`Mq.Kafka.Writer.put_many/2` предупреждает о вызове внутри транзакции** — как
  `Mq.Stream.Writer`. Publish внутри `Transact.run` запрещён (`20-agreements.md`), но на
  Kafka-пути нарушение было молчаливым.

- **`Core.Mq.PromEx`: опция `readers:` — MFA-провайдер, а не список.** Было
  `readers: MyApp.PromEx.Mq.readers()`, стало `readers: {MyApp.PromEx.Mq, :readers, []}` — как
  `watch:` у `Core.Workers.PromEx` и `sizes:` у `Core.Cache.PromEx` (`10-architecture.md`).
  Список процессов принадлежит рантайму потребителя, а не моменту сборки метрик: reader, поднятый
  позже, в статический список не попадал. Без опции polling-группа reader'ов не строится вовсе
  (раньше строилась пустой).
- **`Mq.Stream.Reader` и `Mq.Stream.Writer` проверяют свои опции в `init/1`.** Мусор в них теперь
  `ArgumentError` с именем опции и ожидаемым значением. Раньше `initial_offset: :stored_offset`
  ронял reader `FunctionClauseError` уже в `handle_continue/2` — супервизор уходил в цикл
  рестартов и валил поддерево, а `credit: "2"` давал вечную переподписку с backoff, в которой
  опечатка неотличима от недоступного брокера.
- **Отброшенная запись двигает offset** (`Mq.Stream.Reader`, reliable-режим). Повтор дал бы тот же
  дроп, а без сохранения курсор оставался позади, и хвост из одних нечитаемых записей
  перечитывался и отбрасывался после каждого рестарта. Пишется offset не на каждую запись, а
  одним `store_offset` на серию — когда за дропами не осталось читаемых записей; `commit/1`
  подписчика серию перекрывает. Иначе чанк из полусотни нечитаемых entries давал бы полсотни
  cast'ов в соединение, а на оборванном — столько же `warning`. Накопленное сохраняется и в
  `terminate/2`, рядом со снятием подписки: иначе штатная остановка отдавала бы хвост назад
  брокеру, и он перебирался бы заново на следующем старте.
- **Чанк, пришедший без подписки, игнорируется целиком** (`Mq.Stream.Reader`). Раньше он попадал в
  буфер и в метрику `deliver`, хотя `get` при потерянной подписке отдаёт `:empty`, а переподписка
  буфер сбрасывает: доставленным считалось то, что никто не прочитает.
- **`exit` адаптера описан в контракте и больше не роняет подписчика.** `{:error, _}` в
  `Mq.Writer` / `Mq.ReaderReliable` покрывает отказ брокера, а `GenServer.call` к мёртвому или
  зависшему адаптеру приходит `exit` — теперь это сказано в обоих behaviour вместе с тем, кто его
  ловит: единица работы целиком (`Outbox.Poller` — цикл, `MqSubscriberReliable` — чтение и commit).
  `PubSub.MqSubscriberReliable` раньше падал на `get`/`commit` недоступного reader'а, теперь отдаёт
  цикл `:error` с `:reader_unavailable` и уходит в backoff. Ниже по стеку `exit` в `{:error, _}`
  не превращается: выдав недоступность процесса за отказ брокера, `Delivery.Mq` засчитывал бы
  записи попытку публикации — вплоть до `:failed` из-за инфраструктурного сбоя.
- **`Mq.Kafka.Writer` ловит любое исключение клиента**, а не только `RuntimeError`: klife падает
  исключением там, где контракт ждёт `{:error, _}`, и непойманное уносило `Outbox.Poller`.
  `detail` ошибки `:kafka_publish_failed` сведён к трём формам — атом распознанной причины
  (`:unknown_metadata_for_topic`), `{:error_code, code}` брокера либо текст; было четыре, включая
  сырой кортеж клиента и голое число кода (`detail: 1` → `detail: {:error_code, 1}`).

- **`Mq.Stream.Reader.info/1` отдаёт `dropped_offset`**, а `Core.Mq.PromEx` — gauge
  `mq.reader.chunk_remaining`. Первое объясняет состояние «курсор отстал, а очередь пуста»
  (накопленный, но ещё не сохранённый дроп), второе показывает недопотреблённый чанк: поле
  `chunk_remaining` в `info/1` было, а метрики по нему не было.

- **`Agg.Process.execute` отдаёт версию после commit.** Результат — `{:ok, Version.t() | nil} |
  {:error, Error.t()}` вместо `:ok | {:error, Error.t()}`, одинаково при `enabled: false`, через
  процесс на id и после повторов на `:version_mismatch`; `nil` — команда без событий на пустом
  потоке. Процесс (вышел в v0.2.0) отбрасывал состояние после записи, а версия нужна usecase для
  ответа 202 с `{id, version}` (`app/15-web-api.md`, «Ожидание проекции») и клиенту — для
  следующего `If-Match`: команда, чей ответ несёт версию, шла мимо процесса через `Transact.run`.
  Наружу уходит только версия, не состояние (CQS). Сгенерированный `execute` сужает результат
  паттерном: clause `:ok` или `{:ok, %Agg{}}` по нему — предупреждение при сборке. Telemetry и span
  команды — прежние. Исключение «версии после записи у этого пути нет» убрано из
  `app/10-architecture.md`, «Usecases»; норма — `13-repos.md`, «Процесс агрегата».

  ```elixir
  # было
  with :ok <- Account.Process.execute(id, version, command, context), do: :ok
  # стало
  with {:ok, written} <- Account.Process.execute(id, version, command, context), do: {:ok, written}
  ```

- **`Outbox.Poller`, `Outbox.Cleaner` и `PubSub.MqSubscriberReliable` проверяют опции при старте.**
  Разбор идёт через `Core.Helper.StartOpts`: ошибка конфигурации роняет старт `ArgumentError` с
  меткой процесса и именем опции, а не всплывает в цикле и не подменяется молча
  (`17-otp-concurrency.md`, «`init/1`»). Типы опций и арифметика значений прежние: `retry_max_ms`
  подписчика не меньше `poll_interval_ms`, `retry_min_ms` cleaner'а не больше `interval_ms`.
  Теперь роняют старт:
  - неизвестная опция — было: игнорировалась, и опечатка в необязательной молча давала значение
    по умолчанию. `shutdown:` у `Outbox.Cleaner` тоже неизвестна — его `child_spec/1` её не читал;
  - отсутствие обязательной — было `KeyError` без имени процесса;
  - значение не той формы — было: падало позже и без имени опции. Prim голым значением
    (`batch_size: 10`, `published_ttl: 60`) и не-модуль в `repo:` давали ошибку каждого цикла и
    backoff; `from_message:` / `on_message:` не той арности — `:handler_crashed` на каждом
    сообщении и повторы до DLQ; `context_factory:` не той арности — `BadArityError` в `init/1` у
    поллера и cleaner'а, у подписчика — падение на первом сообщении и цикл рестартов. Ноль в
    интервалах и `max_attempts` — было: цикл без паузы (`poll_interval_ms: 0`, `idle_min_ms: 0`,
    `interval_ms: 0`, `retry_min_ms: 0`) либо DLQ на первой неудаче (`max_attempts: 0`); ноль и
    отрицательный `retry_max_ms` подписчика молча поднимались до `poll_interval_ms`;
  - `topic:` / `dlq_topic:` подписчика не непустой строкой — было: подстановка `"unknown"` /
    `"<topic>.dlq"`, в том числе для `topic: Mq.Topic.new!(...)` вместо строки. Отсутствующие
    опции получают эти значения по-прежнему;
  - `dlq_writer:` без `dlq_handle:` — было: `put(nil, _)` проваливался на каждой попытке DLQ;
    `dlq_handle:` без `dlq_writer:` — было: DLQ молча выключен. Опции задаются только парой;
    `nil` в них по-прежнему означает отсутствие;
  - `name:` (у всех трёх) и `shutdown:` (у поллера и подписчика) не той формы — `ArgumentError`
    из `child_spec/1`; было — отказ супервизора или `GenServer.start_link` без имени процесса.
    `name: nil` — по-прежнему процесс без имени.

  Правка потребителя — значение, а не удаление проверки:

  ```elixir
  # было — старт проходил, метки метрик и DLQ-топик — "unknown" / "unknown.dlq"
  {Core.PubSub.MqSubscriberReliable, topic: Mq.Topic.new!("orders"), ...}
  # стало — ArgumentError «опция :topic — ожидается непустую строку»
  {Core.PubSub.MqSubscriberReliable, topic: "orders", ...}
  ```

- **`Core.Web.Params.version/2` заменён тремя формами разбора `If-Match`.** `version/2` не
  говорил, какую форму брать команде и чтению, и приложения держали свои хелперы с недостающими
  формами. У всех трёх `key \\ :"If-Match"` — имя параметра схемы запроса; `""` и мусор — ошибка
  разбора `Version` (400):
  - `explicit_version/2` — только явная версия: `*` —
    `%Error{kind: :domain, ns: :web, code: :current_not_allowed}` (400), нет параметра —
    `:missing_param`;
  - `expected_version/2` — семантика прежней `version/2`: `*` → `:current`, нет параметра —
    `:missing_param`;
  - `optional_version/2` — нет параметра и `*` → `:current`.

  Результат сужен паттерном: `{:ok, %Version{}}` у `explicit_version/2`,
  `{:ok, %Version{} | :current}` у двух других; у `version/2` вывод типов давал потребителю
  `dynamic()`.
  Норма `app/15-web-api.md`, «Controller»: команда — `explicit_version/2`; `*` на команде —
  `expected_version/2`, только если исход команды не зависит от состояния, которое видел клиент
  (выдача роли, увеличение счётчика); чтение по версии — `optional_version/2`; параметр `If-Match`
  в `operation/2` описывается той же формой. Команда без `If-Match` запрещена: было — нет
  заголовка → `:current`, и забытый заголовок молча затирал конкурентные изменения; стало —
  `explicit_version/2` либо явный `*` через `expected_version/2`.

  ```elixir
  # было
  with {:ok, version} <- Params.version(params), do: Agg.take(id, version, context)
  # стало — команда
  with {:ok, version} <- Params.explicit_version(params), do: Agg.take(id, version, context)
  # стало — команда, чей исход не зависит от увиденного состояния
  with {:ok, version} <- Params.expected_version(params), do: Agg.grant(id, version, context)

  # было — чтение и команда без заголовка шли по :current
  version = if header, do: Version.parse!(header), else: :current
  # стало — чтение
  with {:ok, version} <- Params.optional_version(params), do: ReadRepo.get(id, version, context)
  # стало — команда: explicit_version/2 либо явный `*` через expected_version/2
  ```

### Новое

- **`Core.Es.Projection.Test.with_rebuilding/2` — подставленная пересборка на время блока.**
  При тестовом дереве `await: :inline` ветка неготовой read-модели была недостижима вовсе:
  `await/3` прогоняет проекцию в процессе теста, а иной исход — `RuntimeError`. Хелпер на время
  блока переводит отметку дерева на `await: :poll` и снимает строку чекпоинта, поэтому `await/3`
  внутри отдаёт `:projection_rebuilding` сразу, не читая таймаут вызывающего; в `after`
  возвращает и отметку, и строку — со своей позицией, так что следующий `run_until_idle/2`
  досчитывает события, а не зовёт `clear/0`. Контракт `await/3` не менялся: третьего режима нет,
  опции дерева хелпер берёт из отметки. Принимает модуль или список: отметка общая для ноды, и
  проекция, которую блок ждёт, но не назвал, ушла бы в опрос до своего таймаута. Дерево не
  стартовало — `RuntimeError`, проекция не из `projections:` или дерево запущено
  (`enabled: true`) — `ArgumentError`. Норма — `19-testing.md`, «Ветка неготовой read-модели».

  ```elixir
  conn =
    Core.Es.Projection.Test.with_rebuilding(MyApp.Domain.<BC>.Common.Projection, fn ->
      patch(authed(ctx), "#{@path}/#{id}", body)
    end)

  assert %{"data" => %{"version" => 2}} = json_response(conn, 202)
  ```

- **Ратчет wire-тегов событий: `use Core.Es.Event.TagsCase, otp_app: …`.** Норму
  «тег квалифицирован типом агрегата и уникален на всё приложение» (`app/14-events-outbox.md`)
  каждое приложение держало своим тестом или не держало вовсе: сборка кодека видит один кодек и
  столкновение тегов двух агрегатов ей не видно. Теперь библиотека отдаёт тест-модуль на все кодеки
  приложения (модули с `__es_type__/0`): формат `type:` (`^[a-z][a-z0-9_]*$`), тег — `type:` плюс
  один и более сегментов `.<snake_case>`, уникальность тега и уникальность `type:` между кодеками.
  Теги кодека — значения `tags:` плюс ключи `upcasts:`. `otp_app:` принимает и список приложений:
  `es_events` одна на базу. Записанный тег без префикса снимается адресно — `except_tags:`
  и `except_types:`; уникальность исключениями не снимается. Контракт `use Core.Es.Event.Codec`
  не изменился. Почему тест, а не `CompileError`, — `docs/adr/0020-event-tag-ratchet.md`.

  ```elixir
  # было — своя копия сверки в каждом приложении
  test "теги событий уникальны" do
    for mod <- codec_modules(), do: assert_prefixed(mod)
  end

  # стало — test/my_app/es/event_tags_test.exs
  defmodule MyApp.Es.EventTagsTest do
    use Core.Es.Event.TagsCase,
      otp_app: :my_app,
      async: true
  end
  ```

- **Резерв ключа: неограниченный повтор заменён разбором отказа и кодом
  `:reservation_unresolved`.** `Core.Es.KeyReservation` после отказа вставки читал владельца по
  одному ключу и при пустом ответе уходил в `reserve` заново — без счётчика попыток, внутри уже
  открытой транзакции команды. Теперь отказ разбирается строками области: строка нашего ключа
  называет владельца, строка пары `(scope, aggregate_id)` с другим ключом означает чужую запись
  после нашего `DELETE`, пустой ответ — снятый между вставкой и чтением ключ. Обе причины снимает
  одна следующая попытка, поэтому повтор ровно один; второй отказ подряд —
  `%Error{kind: :app, ns: :es, code: :reservation_unresolved}` с `scope`, `aggregate_id` и
  причиной в detail (реестр кодов — `12-errors.md`). Для корректного вызова исход не изменился:
  занятый ключ по-прежнему `errors.domain(behaviour, code, %{scope: scope})`, clause в каталоге
  `<Aggregate>.Errors` добавлять не нужно. Потребителю, который разбирает `%Error{}` на границе:
  новый код доменным не притворяется и уходит в 500 с логом, а не в 400 «ключ занят». Разбор и
  почему `conflict_target` не сужается — moduledoc `Core.Es.KeyReservation`, «Разбор отказа
  вставки». Норма яруса потребителя (`app/12-errors.md`): clause `:reservation_unresolved` в
  каталоге `<Aggregate>.Errors` MUST NOT — как и `:unknown_event_type`, эту ошибку строит
  библиотека.

- **`Core.Es.Transact` — транзакция команды с повтором по источнику отказа записи.**
  `run/2` отдаёт результат колбэка, `run_counted/2` — `{результат, число повторов}` для telemetry
  вызывающего. Сам открывает `Core.Helper.Transact.run/3` на `Core.Config.dao/0` и повторяет всё
  тело новой транзакцией, пока отказ несёт `source: :storage`; `retries:` по умолчанию 3, паузы
  между попытками нет, вызов внутри открытой транзакции — `ArgumentError`, повтор — `debug`,
  исчерпание — `warning`. Не повторяются сверка ожидаемой версии, список detail (`get_many`),
  detail без `source:` и `{:error, reason}` с не-`%Core.Error{}`. Обёртка повтора в приложении
  (`MyApp.Transact.run(version, fun)`) заменяется на него: о потоке, который отказал, она не
  знает. `Core.Es.Aggregate.Process` исполняет команду через `run_counted/2`.

  Норма яруса потребителя: раздел `app/13-repos.md` «Повтор при `:current`» переименован в
  «Повтор после отказа записи» — команда event-sourced агрегата в теле usecase MUST идти через
  `Core.Es.Transact.run/2` (либо через процесс агрегата), своя обёртка над `Transact.run` —
  MUST NOT; команда state-stored агрегата MAY идти тем же путём.

  ```elixir
  # было — повтор по ожидаемой версии, своя обёртка на приложение
  MyApp.Transact.run(version, fn -> ... end)
  # стало
  Es.Transact.run(fn -> ... end)
  ```

- **Свод приложения-потребителя (`docs/rules/app/*.md`).** Второй ярус свода: нормы, общие для
  любого приложения на `Core.*` — раскладка слоёв и boundary, конвенция usecase и таблица
  «что можно внутри `Transact.run`», профили Codec и реестр плагинов, словарь `ns` и каталоги
  ошибок, раскладка репозиториев и View, теги событий и идемпотентность потребителей, граница
  HTTP, кеш поверх read-пути, дерево процессов и тумблеры, миграции, тесты и ратчеты, состав
  пайплайна `make`, наблюдаемость. Приезжает к потребителю вместе с зависимостью
  (`deps/core/docs/rules/app/`). Приложение переводит свой свод в дельту: у себя остаются
  инвентарь, локальные решения и `DEBT.md`, а нормы, совпадающие с этим ярусом, удаляются —
  копия расходится с оригиналом на первом же `mix deps.update core`. В карте `AGENTS.md`
  приложения и в его `SKILL.md` рядом с локальным файлом и одноимённым сводом библиотеки
  добавляется третья ссылка — `deps/core/docs/rules/app/NN-*.md`. Стандарт яруса, критерий
  «сюда или в локальный свод» и порядок доставки — `deps/core/docs/rules/app/00-index.md`.
  `make rules-check` проверяет оба яруса и падает на пути модуля с корнем конкретного
  потребителя в `app/**` (у `--consumer` этой проверки нет).

  Тема, у которой в приложении нет локального файла (`22-projections.md` есть только в своде
  библиотеки, либо локальный файл опустел после переноса норм), доставляется так же: строкой
  карты `AGENTS.md` с путём `deps/core/…` и скиллом на её файлы в ярусах. Локальный
  `docs/rules/00-index.md` обязателен и несёт карту, словарь имён приложения и ссылки на оба
  стандарта; пересказ стандартов в нём MUST NOT.

  Ссылка между ярусами пишется путём от корня приложения-потребителя
  (`deps/core/docs/rules/13-repos.md`, `deps/core/docs/rules/app/16-caching.md`), внутри своего
  яруса — именем файла. Путь `docs/rules/NN-*.md` в ярусах запрещён: у потребителя он адресует
  его локальный свод, то есть файл соседнего яруса с тем же именем, и отличить это от опечатки
  нельзя. Словесная пометка «(свод приложения)», которой раньше помечались ссылки из свода
  библиотеки, отменена — вместо неё путь. Таблица адресации —
  `deps/core/docs/rules/app/00-index.md`, «Адресация ссылок».

  У `20-agreements.md` скилла нет ни на одном ярусе, поэтому доставляется он импортом: в
  `AGENTS.md` приложения MUST быть три строки — `@deps/core/docs/rules/20-agreements.md`,
  `@deps/core/docs/rules/app/20-agreements.md` и `@docs/rules/20-agreements.md` (последняя —
  если свой файл этой темы есть). Без первых двух ярусы в контекст не попадают вовсе.

  Проверку ведёт один скрипт: `deps/core/scripts/rules_lint.exs --consumer` — так же, как
  `boundary_lint.exs` и `layout_lint.exs`, потребитель зовёт его из `deps/core/scripts/` и своей
  копии не держит (копия расходится и начинает проверять прошлую редакцию стандарта). Режим
  потребителя проверяет форму локального свода, его карты в `00-index.md` и `AGENTS.md`,
  разрешимость ссылок `deps/core/…`, скиллы с тремя файлами темы (и у тем без локального файла),
  импорты `20-agreements.md` и симлинк `CLAUDE.md` → `AGENTS.md`; нет локального индекса —
  нарушение, а не падение скрипта. Цель `rules-check` в `Makefile` приложения меняется на этот
  вызов. Приложению, у которого нет скилла `projections`, после обновления нужны
  `.claude/skills/projections/SKILL.md` со ссылкой на `deps/core/docs/rules/22-projections.md` и
  строка этого пути в карте `AGENTS.md`.

  Приложению, которое уже перевело свод на ярус по его первой редакции, сверить:

  - у read-репозитория свои `Specs` (`read_repo/pg/specs.ex`), общие с write-путём фрагменты MAY
    выноситься; прежняя норма «Specs у агрегата одни, в write-каталоге» снята;
  - доменная ошибка обработки в MQ и фоновой задаче — `{:skip, reason}` с логом, а не повтор до
    DLQ; `{:error, _}` — только сбои, которые чинит повтор;
  - конверсия Prim в `evolve/2` — bang, строка `DEBT.md` под неё больше не нужна;
  - старт: `ensure_available!/0` — только у используемых адаптеров брокера,
    `Core.Outbox.check_singleton!/1` из `start/2` вместо своей копии и ратчет на этот вызов,
    `Core.Outbox.validate_partition!/1` — при нескольких поллерах;
  - `watch_list` — без элементов выключенного поддерева (`required:` плагин не читает); префикс
    имён метрик — `otp_app` из `use PromEx`, а не `telemetry_prefix`;
  - поддерево подписчиков брокера: DLQ-writer → reader и подписчик; подписка при старте —
    опция `Core.PubSub.MqSubscriberReliable` `subscribe: true` (данные — `subscribe_data:`,
    по умолчанию `nil`, только вместе с `subscribe: true`, иначе `ArgumentError` на старте),
    а не процесс-bootstrap с `subscribe/3` последним ребёнком: копии такого процесса расходились
    по семантике отказа, и сбой в лог с нормальным выходом терял подписку молча. Было —
    свой процесс, зовущий `subscribe(subscriber, nil, context)`; стало — ребёнок удаляется,
    подписчику добавляется `subscribe: true`. По умолчанию опция `false`: подписчик, которому
    `subscribe/3` зовут снаружи, работает как раньше, а с опцией внешний вызов получил бы
    `:already_subscribed`;
  - `MyApp.DataCase` поднимает sandbox `start_owner!(DAO, shared: not tags[:async])`; причины
    `async: false` — три группы из `deps/core/docs/rules/19-testing.md`, «Case-модули» (общему
    sandbox `on_exit` не нужен);
  - раскладка репозиториев — в `common/<aggregate>/`, actor-репозиторий — под ACL-фильтр среза;
    раскладка проекции задаётся только ярусом (`app/13-repos.md`), запись о ней в `DEBT.md` не
    нужна;
  - нормы, продублированные ярусом и сводом библиотеки (контракты репозиториев, дерево
    проекций, алерты проекций, runbook и конфигурация outbox, граница HTTP), оставлены в одном
    месте — ссылки локального свода на разделы ярусов проверить по заголовкам.

  Ярус нормирует **текущий** контракт, включая event sourcing: единое хранилище `es_events`
  вместо таблицы и `Event.Repo` на агрегат, `use Core.Es.Aggregate` с `decide` / `evolve` и
  команды `use Core.Es.Cmd`, репозиторий агрегата в common без role-обёрток, повтор при
  `:current`, снапшоты, процесс агрегата, id потока от естественного ключа вместо уникального
  индекса состояния, проекции и их раскладка в приложении, `page_stream` вместо
  `page_by_aggregate`, апкаст вместо «тег неизменяем навсегда», дерево проекций и его опции,
  `Core.Es.Migration` и удаление чекпоинта, тесты через `Core.Es.Aggregate.Test`,
  `Core.Es.EventCompatCase`, `Core.Es.ProjectionCase` и `Core.Es.Projection.Test`, алерты
  `Core.Es.PromEx`. Приложению, собранному на прежней версии,
  `deps/core/docs/rules/app/00-index.md`,
  «Версия библиотеки» даёт таблицу «устаревшая форма → текущая»: по ней видно, что в коде
  читается как норма, но ею уже не является.

- **Свод библиотеки сведён с ярусом потребителя.** Нормы раскладки и эксплуатации приложения
  ушли из `docs/rules/*.md` в `docs/rules/app/*.md`, свод библиотеки оставил контракт `Core.*`:
  раскладка репозиториев, View и проекций, env дерева проекций и `MyApp.Projections`,
  конфигурация `OUTBOX_*`, единственность поллера, runbook `:failed`, Oban-ключи
  идемпотентности, `ContextFactory`, алиасы профилей Codec и репозитория агрегата, ратчеты
  описаний enum и `constraint_errors`. Новое в своде библиотеки:
  - `20-agreements.md`: конверсия Prim в `evolve/2` — bang; `@spec` не нужен экшенам
    контроллера с `operation/2`; версия после записи и id созданного агрегата — результат
    собственного выполнения команды, а не отступление от CQS; `IO.puts` вместо `Logger` —
    MUST NOT (`Credo.Check.Refactor.IoPuts`);
  - `10-architecture.md`, «Граница HTTP» — таблица кодов `Core.Web.ErrorMapper`
    (`:version_mismatch` → 412, `:access_denied` → 403, `auth_codes:` → 401);
  - `12-errors.md` — коды, которые сборка проверяет в каталоге `errors:` у каждого макроса
    репозитория, и таблица `ns`, которые ставит библиотека;
  - `21-observability.md`, «Рекомендованные алерты» — PromQL для outbox, MQ, подписчиков,
    workers и кеша на метриках `my_app_prom_ex_<плагин>_…`;
  - `19-testing.md` — гонки транзакций мимо sandbox (`unboxed_run/2`), `Core.Es.Store.Test`,
    тестовое дерево проекций `await: :inline` стало MUST.

  Линтеры, которые потребитель зовёт из `deps/core/scripts/`, стали строже: `boundary_lint.exs
  --consumer` ловит `Application.compile_env` на ключ `…ReadRepo` так же, как на `…Repo`;
  `layout_lint.exs` — `# ---` перед блоком `# ===== общее =====` и маркер внутри `quote`;
  `rules_lint.exs` — незакрытый fenced-блок и fence в конце строки с кодом. В режиме потребителя
  сообщения всех трёх указывают путь `deps/core/docs/rules/…`. Как править: `compile_env` на
  ReadRepo → `Core.Config.repo!/1`; лишний `# ---` перед `общее` и маркер в `quote` — удалить.

- **`Core.Bind`** — макрос `bind/1`, аналог `use` из Gleam: строки `pattern <- call` разворачиваются
  в цепочку колбэков вместо лестницы отступов у bracket-функций (`File.open`, `Transact.run`,
  `:timer.tc`). Слева `x` / `{:ok, x}` — одноарный колбэк, `[]` — нуль-арный, `[a, b]` — двухарный;
  колбэк дописывается последним аргументом либо встаёт на место маркера `_`
  (`Transact.run(DAO, _, opts)`). Подключается `import Core.Bind`. Цепочки
  `{:ok, _} | {:error, _}` он не заменяет — там `with` с `else`.
- **`Core.Helper.StartOpts`** — проверка опций OTP-процесса в `init/1` (`module!/3`, `atom!/3`,
  `prim!/4`, `binary!/3`, `pos_integer!/4`, `boolean!/4`, `one_of!/5`, `raise_invalid!/4`): `ArgumentError` называет опцию,
  ожидаемое значение и полученное. `Core.Helper.Opts` остаётся про опции `use`-макросов и
  compile-time. Формы для процессов outbox и подписчика: `keys!/3` — неизвестные опции, зовётся
  первым; обязательные `pos_integer!/3`, `fun!/4` (функция заданной арности) и `term!/3` (любое
  значение, кроме `nil`); необязательные `module!/4` (модуль или `nil`), `binary!/4`, `fun!/5`,
  `topics_filter!/4` (`Core.Outbox.topics_filter()`), `name!/3` (`GenServer.name()` или `nil`) и
  `shutdown!/4` (неотрицательное целое, `:infinity` или `:brutal_kill`).
- **`Core.Mq.Stream.Buffer`** — буфер записей подписки и учёт кредитов, вынесенные из
  `Mq.Stream.Reader`: `new/0`, `put_chunk/2`, `take/1`, `len/1`, `remaining/1`. Кредит — число
  in-flight чанков, и его счёт держится на трёх счётчиках сразу; отдельной структурой он
  проверяется без соединения, подписки и GenServer, а reader только выдаёт брокеру то, что
  структура насчитала.
- **`Core.Mq.Client.ensure_available!/1`** — общая проверка «optional-клиент есть и адаптер собран
  с ним»; `Core.Mq.Stream.ensure_available!/0` и `Core.Mq.Kafka.ensure_available!/0` делегируют ей,
  а новый адаптер получает её строкой опций вместо копии `cond`.
- **`Core.Outbox.check_singleton!/1`** — отказ старта включённого outbox в кластере: при
  `enabled?: true` и заданном `cluster_query:` — `ArgumentError` с инструкцией, с
  `allow_cluster?: true` — старт и `warning`; `cluster_query` `nil`, `:ignore` и `""` —
  кластеризации нет. Свод требовал этой проверки, а функции не было: каждое приложение держало
  свою копию в супервизоре очереди, и копии расходились (где-то `""` считался кластером) и не
  везде были покрыты тестом. Значения передаются опциями — ключ кластеризации принадлежит
  приложению. Приложение удаляет свою копию (`Outbox.Supervisor.check_singleton!/0` с
  `clustered?` / `allow_cluster?`), её вызов из `start_link/1` супервизора очереди и её тесты
  (`describe "check_singleton!/0"`) и зовёт проверку из `start/2` до подъёма дерева:

  ```elixir
  outbox = Application.get_env(:core, Core.Outbox, [])

  Core.Outbox.check_singleton!(
    enabled?: Keyword.get(outbox, :enabled, false),
    cluster_query: Application.get_env(:my_app, :dns_cluster_query),
    allow_cluster?: Keyword.get(outbox, :allow_cluster, false)
  )
  ```

  Ратчет приложения — «`start/2` зовёт `check_singleton!/1`»
  (`deps/core/docs/rules/app/19-testing.md`, «Ратчеты»).
- **Трассировка OpenTelemetry на транспорте библиотеки** (`Core.Otel`,
  `Core.Otel.Messaging`, `Core.Otel.LogFilter`). Зависимость — только
  `opentelemetry_api`: без SDK у потребителя все вызовы no-op. Готовые интеграции
  (Phoenix / Ecto / Oban) рвутся на outbox — событие пишется в одном процессе,
  публикуется поллером в другом, читается подписчиком в третьем, — поэтому контекст
  переносится заголовками: `<Aggregate>.Outbox.from_event/1` кладёт `traceparent`
  команды в `Record.headers`, `Delivery.Mq` открывает `"create <topic>"` на каждое
  сообщение и `"send <topic>"` на пачку со ссылками на них, `MqSubscriberReliable` —
  `"process <topic>"` с родителем из заголовков. Имена и структура — по semantic
  conventions messaging; `Core.Otel` при этом предметно нейтрален, словарь semconv
  живёт в `Core.Otel.Messaging`. `Core.Otel.LogFilter.filter/2` — primary-фильтр
  `:logger`, кладущий `trace_id` / `span_id` в metadata (OTLP-экспорт логов для BEAM
  не выпущен). Метрики остаются в PromEx. Подключение — раздел «Трассировка» в README,
  правила — `docs/rules/21-observability.md`.
- **`Delivery.Mq` добавляет к сообщению `traceparent`** — единственный заголовок, который
  доставка ставит от себя. Прикладные заголовки по-прежнему целиком задаёт продюсер записи,
  а `to_message/1` остаётся чистым преобразованием и заголовков не трогает.
- **Конверт доменного события** (`Core.Es.Event.Codec`): `dump_envelope/4` собирает его при
  постановке события в очередь и при записи в event store, разбор идёт через фасад
  (`codec.load(<Aggregate>.Event, data)` → `load/3` плагина). Разбор **safe**: неизвестный тег
  даёт `:unknown_event_type`, отсутствующее обязательное поле — `:invalid_envelope`
  (обе — `ns: :es`), а не падение подписчика. `to_fields/1` / `from_fields/1` — мост к
  транспортам, хранящим поля события врозь.
- **`Core.Prim.UUID` перестал разбирать строку дважды.** `cast/1` больше не зовёт `UUID.info/1`
  перед конверсией: разбор делает сам `string_to_binary!/1`, а невалидное значение по-прежнему
  становится `{:error, {:invalid_uuid, _}}`. `format/2` переводит **каноническую** форму срезкой
  (`:full` — тождественно), к библиотеке обращаясь только для hex, urn и верхнего регистра.
  Поведение не изменилось: любая форма ввода по-прежнему нормализуется, — изменилась цена.
  На поле `uuid` уходит 142 слова вместо 1383 и 0.3 мкс вместо 3.5 мкс; дамп страницы из
  1000 строк с четырьмя форматируемыми полями оставляет 5 МБ мусора вместо 14.5 МБ и вызывает
  1 minor GC вместо 130.
- **`Core.Codec.coerce/2`** — значение без Prim-обёртки → Prim (`cast` + `mutate` leaf-примитива,
  цепочка `Prim.Compose` целиком), и **`Core.Codec.Helper.dump_raw/3`** поверх него: read-путь
  дампит значение обычным `codec.dump/1`, поэтому разойтись с агрегатным путём ему больше нечем.
- **`union:` у `Core.Codec.Plugin`** — модуль-семейство типов для `codec.load/2`; `Core.Es.Event`
  генерирует интроспекцию `__es_payload__/0`, `__es_aggregate_id__/0`, `__es_by__/0`.
- **`Core.Helper.Opts.module_or_config!/4`** — опция-модуль с дефолтом из `Core.Config`,
  подставляемым как **вызов** в рантайме.
- **`Core.Repo.Pg.dao/1`** — Ecto-репозиторий из конфига `@pg`: явный `repo:` либо
  `Core.Config.dao()`.
- **`Core.Web.*` — общая часть границы HTTP** (без новых зависимостей: `plug` и `prom_ex`
  уже были в `deps`, Phoenix и OpenApiSpex не добавляются):
  `Core.Web.Params` (`find` / `get` / `get!` по atom-или-string ключу, `page/2`,
  `explicit_version/2` / `expected_version/2` / `optional_version/2` для `If-Match`),
  `Core.Web.Response` + `Core.Web.Response.Code` (конверт `%{code, messages[, data]}`),
  `Core.Web.ErrorMapper` (`%Error{}` → `{статус, код, текст, уровень лога}`, включая правило
  константного текста на 401), `Core.Web.MetricsPlug`.
  Потребитель расширяется тремя независимыми шагами: свои клозы `map/1` перед
  делегированием в `ErrorMapper.map/2`; свой словарь кодов (`Core.Enum` поверх
  `Core.Web.Response.Code.codes()`); `use Core.Web.Response, codes: MyCode` — конверт
  на этом словаре. Билдер проверяет на компиляции, что словарь целочисленный и покрывает
  базовые значения, которые возвращает `ErrorMapper`.
- **`Core.Helper.Keys`** — camelCase ↔ snake_case ключей map: зеркальная пара
  `camelize/1` / `snakify/1` (рекурсивно по map и спискам, atom- и string-ключи,
  struct проходит значением) и `camelize_key/1` / `snakify_key/1` для одного ключа.
- **`Core.Helper.Map.stringify_keys/1`** — atom-ключи в строки без смены регистра
  (смена регистра — задача `Core.Helper.Keys`).
- **`Core.Repo.Pg.changeset_errors/1`** — ошибки changeset как `%{поле => [текст]}`.
- **`Core.Mutator`** — behaviour (`mutate/2`) и диспетчер мутаторов, зеркало `Core.Validator`.
  Формы шага у `mutate:` / `custom_mutate:` и `validate:` / `custom_validate:` стали одни и те же:
  `{Module, opts}`, `fun/1`, `fun/2` или список любой из них (mutate добрал модульную форму,
  `Core.Validator` — `fun/1`).
- **`pipeline_opts:` у `use Core.Prim`** — опции для шагов `cast` / `mutate` (default — `type_opts`):
  обработке (`trim`, `sec_max_len`) в контракте типа места нет, а шагам она нужна.
- **`Core.Prim.Opts` и `Core.Prim.Wrapper`** — один пролог `use` на все обёртки (набор ключей →
  `kind:` → значения опций) и compile-time проверка **значений**: границы и их порядок, `%Regex{}`,
  `%Date{}` / `%DateTime{}`, IANA-зона `tz:`, версия UUID, boolean-опции. Ошибка в опции обязана
  падать `CompileError` на `use`: в рантайме она приходит доменной ошибкой первого `new/1`, где
  неотличима от невалидного ввода пользователя.
- **`Core.Codec.coercible_kinds/0` и `Core.Codec.coercible?/1`** — kinds, значение которых read-путь
  приводит к Prim (форматируемые профилем плюс `:string` / `:integer`). Единственный источник
  списка: по нему `Core.View` типизирует поля `prim:`, а `Codec.Redump` проверяет спеку формы.
- **`type:` у `Core.Context.Accessor`** — модуль значения: спеки сужаются с `term()` до `<Mod>.t()`,
  а `put/2` принимает только `%<Mod>{}` — чужое значение отсекается на компиляции, а не всплывает
  в репозитории. Сгенерированные функции стали `defoverridable`.
- **`except:` у `Core.Helper.Keys.camelize/2` и `snakify/2`** — список ключей (atom или строка),
  которые не преобразуются: регистр ключа сохраняется, значение под ним не обходится вовсе.
  Нужно для free-form нагрузки на границе HTTP (`metadata`, `payload`), где ключи задаёт не
  контракт API и camelCase их ломает. Арность прежних вызовов не изменилась (`opts \\ []`).
- **`Core.Helper.Opts.atom!/3`** — чтение опции-атома (не `nil`) с `CompileError` вместо тихого
  прохода значения другого типа.
- **Апкаст событий в кодеке агрегата: `upcasts:` + `upcast/2` у `Core.Es.Event.Codec`.** Версия
  схемы события — его тег: несовместимое изменение нагрузки или переименование тега — новый тег,
  а записанные события старого приводятся к текущей схеме при загрузке по семейству
  (`InCodec.load(<Aggregate>.Event, data)`) до выбора модуля. Строки хранилища не переписываются.
  Колбэк `upcast(old_tag, envelope)` отдаёт нагрузку следующего тега; цепочка идёт по шагам
  (v1 → v2 → v3), заголовок конверта не меняется, одно записанное событие — одно прочитанное.
  `CompileError`: источник в `tags:`, цель ни в `tags:`, ни источником, цикл, непустая карта без
  `upcast/2`. Интроспекция — `__es_mods__/0` и `__es_upcasts__/0`; `types/0` и `mod_by_tag/1`
  источников не видят. Правило свода «upcast по `aggregate_version`» снято: версия агрегата не
  разделяет потоки, начатые до и после выкладки (`docs/adr/0010-event-evolution-tag-upcast.md`).

  ```elixir
  @tag_by_mod %{Event.Created => "user.created.v2"}
  @upcasts %{"user.created" => "user.created.v2"}

  use Es.Event.Codec,
    event: User.Event,
    type: "user",
    tags: @tag_by_mod,
    upcasts: @upcasts

  @impl true
  def upcast("user.created", envelope), do: %{"login" => field(field(envelope, :payload), :name)}
  ```
- **Хранилище событий: `es_events`, `Core.Es.Store.append/5` и страница потока
  `page_stream/4`.** Одна таблица событий на приложение, общая для event-sourced и state-stored
  агрегатов; DDL — `Core.Es.Migration` (`up/0` / `down/0`), миграция потребителя делегирует ему, как
  `Core.Outbox.Migration`; она же создаёт `es_snapshots` — снапшоты event-sourced агрегатов — и
  `es_checkpoints` — чекпоинты проекций (база, где миграция из этого цикла уже накатана,
  откатывает и накатывает её заново). Поток —
  тип агрегата (`type:` кодека событий) и `aggregate_id`;
  глобальная позиция — пара `(xid, number)`, при которой запись не ждёт commit чужих транзакций
  (`docs/adr/0008-shared-event-table-xid8-position.md`). `append` пишет пачку потоков одного
  типа в транзакции `DAO` вызывающего и отвергает занятую версию, событие в потоке с более
  поздним `xid` и, с `continuous?: true`, первую версию потока не вслед за головой. Отказ —
  ошибка, которую строит колбэк вызывающего из `%{aggregate_id, expected, actual}`; транзакция
  в aborted не переходит. Записанное тест читает `Core.Es.Store.Test.events!/2`.
  `@repo.page_stream(id, limit, offset, context)` отдаёт страницу потока —
  `Pagination.Result` из `Es.Event` по возрастанию версии с `count` всего потока: апкаст
  действует, нечитаемое событие — `{:error, _}` на всю страницу. Доступ она не проверяет, а
  пустой поток — страница с `count: 0`, поэтому права и существование агрегата usecase
  проверяет до чтения — `ReadRepo.get(id, :current, context)`. Функцию генерирует
  write-репозиторий агрегата любого вида: `use Core.Es.Aggregate.Repo.Pg` (колбэк
  `use Core.Es.Aggregate.Repo`) и `use Core.Repo.Pg.StateStored` (по `event_codec:`, колбэка в
  `use Core.Repo` нет); голова — закрытый struct ID агрегата, результат сужен до
  `{:ok, %Pagination.Result{}} | {:error, _}`. ID другого агрегата, опечатка в поле страницы и
  невозможная clause по результату — предупреждение при сборке вызывающего. Прежняя форма
  `Core.Es.Store.page_stream(Agg.Event.Codec, id, limit, offset, context)` принимала кодек и ID
  параметрами, и сборка молчала: ID заказа при кодеке `Account` давал пустую страницу потока
  `account` с чужим uuid. Реализация переименована в `Core.Es.Store.read_stream/5`
  (`@doc false`): с прежним именем старый вызов собирался бы молча, теперь он даёт
  предупреждение `Core.Es.Store.page_stream/5 is undefined or private`. Тестовый дублёр behaviour
  `use Core.Es.Aggregate.Repo` получает колбэк `page_stream/4`.

  ```elixir
  # было — собиралось, отдавало пустую страницу потока `account` с uuid заказа;
  # теперь — warning: Core.Es.Store.page_stream/5 is undefined or private
  Core.Es.Store.page_stream(Account.Event.Codec, order_id, limit, offset, context)

  # стало — warning: incompatible types given to MyApp.Domain.<BC>.Common.Account.Repo.Pg.page_stream/4
  @repo.page_stream(order_id, limit, offset, context)
  ```

  У потребителя — миграция:

  ```elixir
  defmodule MyApp.Repo.Migrations.CreateEsEvents do
    use Ecto.Migration

    defdelegate up, to: Core.Es.Migration
    defdelegate down, to: Core.Es.Migration
  end
  ```
- **`Core.Es.EventCompatCase` — golden-фикстуры событий проверяет библиотека.** Тест-модуль
  `use Core.Es.EventCompatCase, event_codec: Agg.Event.Codec, async: true` генерирует четыре
  теста: у каждого тега `types/0` есть фикстура; каждая фикстура, кроме источников `upcasts:`,
  несёт в `type` тег из имени файла и грузится фасадом `Core.Config.codec/0` через семейство; у
  каждого источника `upcasts:` есть фикстура; она несёт его тег и грузится апкастом.
  Event-sourced агрегат передаётся `aggregate:` — кодек берётся из его `__es_event_codec__/0`.
  Полноту `evolve` case не проверяет: пятый тест — `evolve(%Agg{id: aggregate_id}, событие)` на
  фикстуре каждого тега — удалён, её проверяет сборка репозитория агрегата (пункт «Event-sourced
  агрегат»); опция `aggregate:` осталась. Семейство
  событий, тип агрегата и карта апкастов берутся из кодека, фикстуры —
  `test/support/fixtures/events/<тип агрегата>/<тег>.json`, другой каталог — `fixtures:`.
  `async:` уходит в `ExUnit.Case` (по умолчанию `true`) и пишется явно ради
  `Credo.Check.Refactor.PassAsyncInTestCases`. Инварианты — контракт кодека библиотеки, поэтому
  case живёт в ней, а не копируется в каждое приложение, где копии молча расходятся. Свой case
  потребителя заменяется:

  ```elixir
  # было
  use MyApp.EventCompatCase,
    codec: MyApp.Codec.Internal,
    event: User.Event,
    aggregate_id: User.ID,
    fixtures: "test/support/fixtures/events/user"

  # стало — каталог по умолчанию берётся из type: кодека, иной задаётся fixtures:
  use Core.Es.EventCompatCase,
    event_codec: User.Event.Codec,
    async: true
  ```
- **`Core.Repo.ConstraintErrorsCase` — сверку `constraint_errors` проверяет библиотека.**
  Тест-модуль `use Core.Repo.ConstraintErrorsCase, otp_app: :my_app, async: true` генерирует пять
  тестов по репозиториям приложения — модулям `otp_app:` с `__constraint_errors__/0`: каждый ключ
  `constraint_errors:` write-репозитория объявлен в `changeset/2` (по `error_type`); каждое
  ограничение `changeset/2` покрыто маппингом; имена ограничений `changeset/2` и ключи
  `constraint_errors:` в `children:` есть у своей таблицы в БД; каждый FK дочерней таблицы, кроме
  FK по колонке `fk:`, покрыт маппингом; read-репозиторий `constraint_errors:` не объявляет.
  Write-репозиторий — модуль с любым из `Core.Repo.write_methods/0` (`insert/3` / `update/3` /
  `save/3`): репозиторий `only: ~w(get save)a` идёт тем же путём, что и с `insert` / `update`.
  `__constraint_errors__/0` и `__children_constraint_errors__/0` генерируются ради этой сверки, а
  сам тест приложения копировали почти байт в байт — копии расходятся молча, поэтому case живёт в
  библиотеке. Списка исключений у case нет. Ратчет приложения заменяется:

  ```elixir
  # было — test/my_app/repo/constraint_errors_test.exs: свои тесты и запросы к pg_constraint
  defmodule MyApp.Repo.ConstraintErrorsTest do
    use MyApp.DataCase, async: true

    test "каждый маппинг constraint_errors объявлен в changeset/2" do
      for repo <- write_repos(), do: assert_declared(repo)
    end
  end

  # стало
  defmodule MyApp.Repo.ConstraintErrorsTest do
    use Core.Repo.ConstraintErrorsCase,
      otp_app: :my_app,
      async: true
  end
  ```
- **`Core.Enum.DocsCase` — описания значений `Core.Enum` проверяет библиотека.** Тест-модуль
  `use Core.Enum.DocsCase, otp_app: :my_app, async: true` генерирует три теста по enum приложения —
  модулям `otp_app:`, которые отбирает `Core.Enum.enum?/1`: у enum есть таблица значений в
  `@moduledoc` (заголовок `| Значение |`); каждое значение `values/0` описано её строкой; первая
  ячейка каждой строки — существующее значение. Приложение без единого enum валит тест-модуль:
  неверный `otp_app:` иначе прошёл бы вхолостую. Норма `11-domain.md` держалась только ратчетом
  приложения, который копировали из приложения в приложение, и копии уже разошлись: отбор модулей
  эвристикой по экспортам вместо `Core.Enum.enum?/1`, у одних — `String.to_atom/1` и нестрогая
  форма ячейки, у других — строгая. Ратчет приложения заменяется:

  ```elixir
  # было — test/my_app/enum_docs_test.exs: свой отбор модулей и разбор таблицы
  defmodule MyApp.EnumDocsTest do
    use ExUnit.Case, async: true

    test "у каждого enum описаны все значения и только они" do
      for mod <- enum_modules(), do: assert_documented(mod)
    end
  end

  # стало
  defmodule MyApp.EnumDocsTest do
    use Core.Enum.DocsCase,
      otp_app: :my_app,
      async: true
  end
  ```

  Форма ячейки теперь записана в норму (`11-domain.md`, «Описание значений в `@moduledoc`»):
  значение в форме `inspect/1` в обратных кавычках. Ячейка `| new |` после перехода валит тесты
  «не описано» и «несуществующее значение» — правится в `` `:new` ``; таблица значений под другим
  заголовком — тест «нет таблицы», заголовок правится в `| Значение |`.
- **Event-sourced агрегат: `Core.Es.Aggregate`, `Core.Es.Cmd`, `Core.Es.Aggregate.Test`.**
  Агрегат, чей источник истины — события, рядом со state-stored. Автор пишет под
  `use Core.Es.Aggregate, event_codec:` два колбэка: `decide(команда, состояние)` →
  `{:ok, [черновик события]} | {:error, Error.t()}` и `evolve(состояние, событие)` →
  состояние. Библиотека генерирует `fold/2` (свёртка истории от любого состояния; разрыв версий
  или чужой `aggregate_id` — `ArgumentError`), `fold/3` (результат `decide` одной команды —
  несколько событий автор сворачивает через `with`), чистый шаг `execute/2` →
  `{:ok, {[Es.Event], состояние}} | {:error, _}` и `__es_event_codec__/0`. `id` события,
  `aggregate_id`, версии по порядку от `state.version`, `by` и `at` из команды ставит библиотека,
  она же ведёт `id` / `version` состояния — в отличие от state-stored агрегата, домен версию не
  трогает; модуль события не из кодека агрегата — `FunctionClauseError`, без `id` / `version` в
  `defstruct` — `CompileError`. Команда — `<Aggregate>.Cmd.<Name>` с `use Core.Es.Cmd`: `by` и
  `at` обязательны в `@enforce_keys`, иначе `CompileError` — автор и момент события приходят из
  данных команды, а не из `Context`. Решения тестируются без БД:
  `Core.Es.Aggregate.Test.given(state, results, by:, at:)` → состояние, then — короткая форма
  результата `decide/2`.

  Ошибки вызова видит компилятор (`docs/adr/0014-consumer-type-safety-by-inference.md`):
  `execute/2` зовёт `decide(command, state)` в модуле агрегата, а не библиотека через
  модуль-переменную, поэтому домен команды — clauses `decide/2`, и команда другого агрегата или
  без clause в `decide` — предупреждение при сборке, а не `FunctionClauseError` в транзакции.
  Головы `execute/2` и `fold/2,3` принимают только `%Agg{}`, результат сужен до
  `{:ok, {[Es.Event], %Agg{}}} | {:error, _}` и `%Agg{}`: опечатка в поле состояния и невозможная
  clause по результату ловятся при сборке. Сужение сгенерировано с `generated: true`, и у
  агрегата, чей `decide` никогда не ошибается или только ошибается, ложных предупреждений нет.

  Полноту `evolve/2` проверяет сборка репозитория агрегата: `use Core.Es.Aggregate.Repo`
  генерирует на каждое событие кодека функцию-проверку (`Core.Es.Check`) с литеральным вызовом
  `Agg.evolve(%Agg{} = state, %Event.Mod{payload: %Payload{}} = event)`. Событие без clause,
  опечатка в ключе `%{state | …}` и в поле нагрузки, не суженной паттерном `%Payload{}`, —
  предупреждение на строке `use`, и имя функции в нём называет нарушенное утверждение. Прежде
  пропущенную clause находил только тест `EventCompatCase` с `aggregate:` — при прогоне и у того,
  кто его подключил, — а опечатки падали `KeyError` при свёртке; тест удалён. Агрегат без
  репозитория полноту не проверяет. Кодек агрегата теперь грузится при сборке репозитория, а
  макрос занимает в модуле behaviour имена функций-проверок `"evolve/2 принимает <Event>"/2`.
  Код потребителя не меняется: сборка с `--warnings-as-errors` падает там, где `evolve` был
  неполон всегда, — правится `evolve`.

  ```text
  # было — тест при прогоне
  1) test у evolve/2 есть клауза события каждого тега (MyApp.Domain.<BC>.Common.Account.EventCompatTest)
     {:error, %{unhandled: [{"test/support/fixtures/events/account/account.closed.json", Event.Closed}]}}

  # стало — предупреждение при сборке
  warning: incompatible types given to MyApp.Domain.<BC>.Common.Account.evolve/2:
  └─ lib/my_app/domain/<bc>/common/account/repo.ex:2: MyApp.Domain.<BC>.Common.Account.Repo."evolve/2 принимает MyApp.Domain.<BC>.Common.Account.Event.Closed"/2
  ```

  Элемент результата `decide/2` — черновик события — строит само событие: `use Core.Es.Event`
  генерирует `draft(%Payload{} = payload)` у события с нагрузкой и `draft()` у события без неё.
  Кортеж, собранный вручную, ни с чем не сверялся: нагрузка другого события и событие с нагрузкой
  без неё падали `FunctionClauseError` / `UndefinedFunctionError` в транзакции. У `draft` модуль
  нагрузки стоит в голове, и те же ошибки — предупреждение при сборке: чужая нагрузка —
  `incompatible types`, неверная арность — неопределённая функция. Событие не из кодека агрегата
  сборка не ловит — оно по-прежнему падает `FunctionClauseError` при исполнении команды. Модуль
  нагрузки, общий у нескольких событий, законен: `draft` у каждого события свой. Черновик живёт в
  событии, а не в кодеке: к wire он отношения не имеет (ADR-0014). `draft` возвращает прежний
  кортеж, поэтому `given/3` и тесты с `{:ok, [Event.Closed]} = decide(…)` не меняются; кортеж
  вручную библиотека по-прежнему принимает, но свод требует `draft` (`11-domain.md`). Нагрузку
  сверяет только вызов у литерала события. Модуль события в переменной (`&event.draft(&1)`) сборка
  не проверяет вовсе — это вызов через модуль-переменную, и свод его запрещает; захват
  `&Event.X.draft/1` сверяет арность, а нагрузку элементов списка не видит ни одна форма. Событие
  другого агрегата сборка не ловит — `FunctionClauseError` при исполнении команды, поэтому у каждой
  ветки `decide` нужен тест через `given/3`. Кортеж от `draft` сборка не отличает и на прежнюю
  форму не предупреждает — однострочные формы находит поиск:
  `grep -rnE '\{Event\.[A-Z][A-Za-z]*, |\[Event\.[A-Z][A-Za-z]*\]|Enum\.map\((.*, )?&\{[a-z_]+, &1\}' lib`.

  ```elixir
  # было
  def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
    do: {:ok, [{Event.Renamed, Event.Renamed.Payload.new(name)}]}

  def decide(%Cmd.Freeze{}, %__MODULE__{status: :open}), do: {:ok, [Event.Frozen]}

  # стало
  def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
    do: {:ok, [Event.Renamed.draft(Event.Renamed.Payload.new(name))]}

  def decide(%Cmd.Freeze{}, %__MODULE__{status: :open}), do: {:ok, [Event.Frozen.draft()]}

  # список черновиков — было `Enum.map(role_ids, &{event, &1})`
  Enum.map(role_ids, &Event.RoleGranted.draft/1)
  ```

  ```elixir
  defmodule MyApp.Domain.<BC>.Common.Account do
    use Core.Es.Aggregate,
      event_codec: MyApp.Domain.<BC>.Common.Account.Event.Codec

    defstruct id: nil, version: nil, name: nil, status: nil

    @impl true
    def decide(%Cmd.Freeze{}, %__MODULE__{status: :open}), do: {:ok, [Event.Frozen.draft()]}

    @impl true
    def evolve(state, %Event.Frozen{}), do: %{state | status: :frozen}
  end

  # тест решения
  state = given(%Account{id: id}, [Event.Opened.draft(payload)], by: by, at: at)
  assert {:ok, [Event.Frozen]} = Account.decide(%Cmd.Freeze{by: by, at: at}, state)
  ```
- **Write-репозиторий event-sourced агрегата: `Core.Es.Aggregate.Repo` и
  `Core.Es.Aggregate.Repo.Pg`.** Изменяющий usecase читает состояние, решает и пишет события в
  теле одной функции — `get_decision` → `Agg.execute/2` → `append` под одним `Transact.run`.
  Строки состояния нет: `get(id, version, context)` сворачивает поток агрегата через `fold/2`;
  пустой поток при `:current` — `%Agg{id: id, version: nil}`, а не `:not_found` (существование
  решает `decide`), `%Version{}` мимо головы потока — `:version_mismatch` (у пустого `actual: nil`).
  `get_decision(id, version, context, fun)` — чтение с решением `fun.(state)` → `{:ok, _} |
  {:error, _}` (`docs/adr/0016-explicit-version-on-unborn-aggregate.md`): явная `%Version{}` на
  пустом потоке сверяется после решения — ошибка `fun` отдаётся как есть, принятое решение (в том
  числе без событий) — `:version_mismatch` с `actual: nil`; непустой поток мимо версии —
  `:version_mismatch` без вызова `fun`. Так существование агрегата решает домен и при `If-Match`:
  команда над незаведённым агрегатом получает свою доменную ошибку, а не отказ предусловия.
  `get` / `refresh` / `get_many` контракт не меняют. Команда с явной версией SHOULD идти через
  `get_decision` или процесс агрегата; свёртка `:version_mismatch` с `actual: nil` в незаведённый
  агрегат в коде потребителя — MUST NOT, запись в `fun` — MUST NOT (`13-repos.md`;
  `app/10-architecture.md` и `app/15-web-api.md` — `If-Match` над незаведённым агрегатом,
  `app/13-repos.md` — тело команды `get_decision` → `Agg.execute/2` → `append`).
  `get_many(pairs, context)` читает все потоки одним запросом и отдаёт одну `:version_mismatch`
  на все расхождения; `refresh(state, version, context)` дочитывает хвост после `state.version`;
  `page_stream(id, limit, offset, context)` — страница потока (пункт «Хранилище событий»).
  `append(events, context)` сам открывает транзакцию: `outbox.from_events` →
  `Core.Es.Store.append` с непрерывностью потока → `Outbox.Repo.append`; пачка потоков одного
  типа атомарна, `[]` — `:ok` без запросов. Behaviour — `use Core.Es.Aggregate.Repo, aggregate:,
  id:`, реализация — `use Core.Es.Aggregate.Repo.Pg, behaviour:, aggregate:, id:, errors:,
  outbox:` (+ `repo:`, `codec:`, `snapshot:`), резолв — по конвенции `<Behaviour>.Pg`; кодек
  событий берётся из агрегата. `CompileError`: нет `outbox:`, в `errors:` нет `:version_mismatch`, Prim агрегата
  кодека не равен `id:`, событие `outbox:` не из семейства кодека, `behaviour:` без колбэков
  `Core.Es.Aggregate.Repo`. Telemetry —
  `[:es, :aggregate, :load]` на вызов (у `get_decision` — `op: :get_decision`, `result` — сверка до
  решения) и `[:es, :aggregate, :fold]` на поток, span'а нет. Один репозиторий на агрегат в
  common-слое, без `default_filters`, `Repo.Sc` и `delete` (`13-repos.md`, «Write event-sourced
  агрегата»). Головы принимают только `%Agg.ID{}` / `%Agg{}`, результат сужен: `get` / `refresh` —
  `{:ok, %Agg{}}`, `get_decision` — `{:ok, _} | {:error, _}`, `get_many` — `{:ok, list}`,
  `append` — `:ok | {:error, _}`, `page_stream` — `{:ok, %Pagination.Result{}} | {:error, _}`;
  опечатка в поле прочитанного состояния и clause `{:ok, _}` по результату `append` —
  предупреждение при сборке.

  ```elixir
  # было — свёртка отказа предусловия хелпером приложения
  Transact.run(DAO, fn ->
    with {:ok, account} <- blank(@repo.get(id, version, context), id),
         {:ok, {events, _account}} <- Account.execute(account, command),
         do: @repo.append(events, context)
  end)

  # стало
  Transact.run(DAO, fn ->
    with {:ok, {events, _account}} <-
           @repo.get_decision(id, version, context, &Account.execute(&1, command)),
         do: @repo.append(events, context)
  end)
  ```

  Снапшоты — `snapshot: [every: N, version: V]`: длинный поток больше не сворачивается с начала
  на каждом чтении. `get` / `get_decision` / `get_many` / `refresh` читают снапшот из `es_snapshots` и хвост
  потока после него тем же одним запросом; свернули у потока не меньше `every` событий — один
  upsert на вызов после commit, вне транзакции — сразу; `append` снапшоты не пишет. Снапшот —
  кэш, а не источник истины: маркер (md5 модуля агрегата, кодека событий и модулей событий плюс
  `version:`) сбрасывает его при правке этого кода, битый снапшот даёт `warning` и полную
  свёртку, удаление строк корректность не меняет. `every:` обязателен; `version:` — по
  умолчанию 1 и поднимается с правкой кода вне этих модулей, от которого зависит `evolve`; без
  `snapshot:` снапшоты выключены. Telemetry снапшотов — `snapshot_hit` / `snapshot_miss` /
  `snapshot_rejected` в `[:es, :aggregate, :load]`, тег `snapshot` в `[:es, :aggregate, :fold]`
  и `[:es, :snapshot, :write]` (`13-repos.md`, «Снапшоты»).

  ```elixir
  use Core.Es.Aggregate.Repo.Pg,
    behaviour: MyApp.Domain.<BC>.Common.Account.Repo,
    aggregate: Account,
    id: Account.ID,
    errors: Account.Errors,
    outbox: Account.Outbox,
    snapshot: [every: 100]
  ```
- **Проекции: `Core.Es.Projection` и `Core.Es.Projection.Test`.** Read-модель строится из событий
  хранилища агрегатов обоих видов в порядке глобальной позиции, а чекпоинт (`es_checkpoints`)
  меняется в одной транзакции с ней: событие не обрабатывается дважды и не теряется
  (`docs/adr/0009-projections-read-event-store.md`). Объявление —
  `use Core.Es.Projection, name:, events:, version:` (+ `repo:`, `codec:` из `Core.Config`) с
  колбэками `project(event)` и `clear()` → `:ok | {:error, Error.t()}`. `events:` — модули
  событий; их кодек — `<Aggregate>.Event.Codec` по раскладке `docs/rules/app/13-repos.md`, тип
  агрегата — его `type:`. Тег, известный кодеку, но не объявленный, пачка пропускает без загрузки,
  неизвестный кодеку — ошибка без сдвига чекпоинта. `CompileError`: нет `project/1` или `clear/0`;
  `name:` не непустая строка; `version:` не целое ≥ 1; в `events:` семейство, не событие, событие
  без кодека `<Aggregate>.Event.Codec` с `type:` или вне его `tags:`.

  `Core.Es.Projection.run_once(projection, batch_size: 100)` — одна пачка в транзакции `DAO`:
  `pg_try_advisory_xact_lock` по имени (не взята — `:locked`); строки чекпоинта нет или её версия
  ниже `version:` — `clear/0` и чекпоинт в начале истории; версия строки выше — `:outdated`; иначе
  `project/1` на события после чекпоинта и CAS по прочитанной строке — `:processed`, событий нет —
  `:idle`. Ошибка или исключение колбэка откатывает пачку и
  отдаёт `{:error, Error.t()}`; исключение — прикладная `:projection_raised` с модулем исключения
  в detail, текст — в `warning`. Внутри `Transact.run` — `ArgumentError`. Тест прогоняет проекцию
  `Core.Es.Projection.Test.run_until_idle(projection | [projection])` на `Core.DataCase` с
  `async: false` после записи через репозиторий. Пачка с работой идёт в корневом span'е
  `"project <имя>"` — `Core.Otel.Es.project/3` поверх нового `Core.Otel.root_span/3`. Нормы — новый
  свод `docs/rules/22-projections.md` (skill `projections`); сводам приложений с таблицей «Файл
  библиотеки» в `00-index.md` — строка `22-projections.md`.

  Пересборка на месте — подъёмом `version:` (`docs/adr/0011-projection-rebuild-by-version.md`):
  строка чекпоинта хранит версию и цель пересборки. Пачка новой версии зовёт `clear/0`, ставит
  чекпоинт в начало с целью — последней позицией событий типов проекции, видимой пачке, — и пишет
  `info` `projection= from_version= to_version=`; пачка, дошедшая до цели, пишет `info` «цель
  пересборки достигнута» — у новой проекции это признак «догнала». Код с версией ниже строки
  получает `:outdated` и событий не читает, `run_until_idle` отдаёт `{:error, :outdated}`;
  понижения версии нет. Строку чекпоинта проекции, убранной из кода, удаляет миграция
  потребителя — `Core.Es.Migration.delete_checkpoint/1`; библиотека строк сама не удаляет. Когда
  поднимать `version:`, новая проекция в три выкладки и удаление — `22-projections.md`.

  ```elixir
  defmodule MyApp.Domain.<BC>.<Actor>.AccountList.Projection do
    alias MyApp.Domain.<BC>.Common.Account

    use Core.Es.Projection,
      name: "account_list",
      events: [Account.Event.Opened, Account.Event.Closed]

    @impl true
    def project(%Account.Event.Opened{} = event), do: insert_row(event)

    def project(%Account.Event.Closed{} = event), do: close_row(event)

    @impl true
    def clear do
      {_count, nil} = MyApp.DAO.delete_all(AccountList.Row)
      :ok
    end
  end

  # тест: запись через репозиторий → прогон → ReadRepo
  assert :ok = Core.Es.Projection.Test.run_until_idle(AccountList.Projection)

  # миграция, удаляющая таблицы проекции, убранной из кода
  def up do
    drop table(:account_list)
    Core.Es.Migration.delete_checkpoint("account_list")
  end
  ```

  Полноту `project/1` проверяет сборка проекции: `use Core.Es.Projection` генерирует на каждый
  модуль `events:` функцию-проверку (`Core.Es.Check`) с литеральным вызовом
  `project(%Event.Mod{payload: %Payload{}} = event)`. Модуль без clause и опечатка в поле
  нагрузки, не суженной паттерном `%Payload{}`, — предупреждение на строке `use`, и имя функции в
  нём называет нарушенное утверждение. Прежде пропущенную clause находил только тест
  `Core.Es.ProjectionCase` — при прогоне и у того, кто его подключил, — а в проде такое событие и
  опечатка откатывали пачку `:projection_raised`; тест удалён (пункт «`Core.Es.ProjectionCase`»).
  Макрос занимает в модуле проекции имена `@es_use_line` и функций-проверок
  `"project/1 принимает <Event>"/1`. Код потребителя не меняется: сборка с `--warnings-as-errors`
  падает там, где `project/1` был неполон всегда, — правится `project/1`.

  ```text
  # было — тест при прогоне
  1) test у project/1 есть клауза каждого модуля events: (MyApp.Domain.<BC>.<Actor>.AccountList.ProjectionCaseTest)
     {:error, %{unhandled: [{"test/support/fixtures/events/account/account.closed.json", Account.Event.Closed}]}}

  # стало — предупреждение при сборке
  warning: incompatible types given to project/1:
  └─ lib/my_app/domain/<bc>/<actor>/account_list/projection.ex:4: MyApp.Domain.<BC>.<Actor>.AccountList.Projection."project/1 принимает MyApp.Domain.<BC>.Common.Account.Event.Closed"/1
  ```
- **Дерево проекций: `Core.Es.Projection.Supervisor`.** Приложение ставит в своё дерево
  `{Core.Es.Projection.Supervisor, projections: [...], enabled: ...}` — и на каждой ноде читатели
  `Core.Es.Projection.Reader`, по одному на проекцию под именем её модуля, сами гоняют пачки
  проекций: их будит `Core.Es.Store.append/5` после commit через `Core.Es.Projection.Registry`
  (`keys: :duplicate`), а между событиями они опрашивают хранилище с backoff.
  Внутри — `rest_for_one`: Registry → `one_for_one` читателей → `one_for_one` слушателей канала
  сигнала чекпоинта `Core.Es.Projection.Listener`, по одному на каждый различный `repo:`
  проекций; падение слушателя читателей не трогает; второй супервизор на ноде не стартует. Опции
  общие на дерево: обязательны `projections:` и `enabled:`; `batch_size` 100, `idle_min_ms` 50,
  `poll_interval_ms` 1 000, `retry_min_ms` 1 000, `retry_max_ms` 30 000, `shutdown` 30 000,
  `await: :poll` — режим `Projection.await/3`, `await_min_ms` 10 и `await_max_ms` 100 —
  его шаг опроса, `notifications: true` — сигнал чекпоинта между нодами (пункт
  «Read-after-write»).
  Config и env библиотека не читает — README рекомендует env `ES_PROJECTIONS_*` в `runtime.exs`.
  Модуль без `use Core.Es.Projection`, дубль `name:` или недопустимая опция —
  `ArgumentError` при любом `enabled:`; `enabled: false` и `projections: []` — `:ignore` с `info`;
  любой старт ставит отметку в `:persistent_term` (список проекций и опции).

  Слушатель держит `Postgrex.Notifications` с `sync_connect: false` и `auto_reconnect: true`:
  подписка на канал — после `init/1`, недоступная база старт дерева не роняет, после разрыва
  соединение и подписка восстанавливаются сами. Соединение — `repo.config()`, поверх — keyword из
  `notifications:`: нода открывает по соединению на каждый различный `repo:` проекций, и их
  учитывают лимиты базы и пулера. `LISTEN` через pgbouncer в transaction mode уведомлений не
  получает — слушателю нужен прямой хост: `notifications: [hostname: "db-direct"]`. Приложению на
  одной ноде хватает сигнала внутри VM: `notifications: false` — ни слушателей, ни `NOTIFY` пачек
  ноды. `notifications:` — не `true`, `false` или keyword — `ArgumentError` при любом `enabled:`;
  нода с `enabled: false` соединений не открывает.

  Цикл читателя: `:processed` — следующая пачка сразу; `:idle` / `:locked` — от `idle_min_ms` с
  удвоением до `poll_interval_ms`, `wake` в ожидании — цикл сразу; отказ пачки, исключение, exit,
  throw или недоступная БД — повтор от `retry_min_ms` с удвоением до `retry_max_ms` без пропуска
  события и без рестарта процесса, `warning` на попытку с `projection= position= event_id=
  attempt=`; `:outdated` — через `poll_interval_ms`, `warning` один раз. На повторе и `:outdated`
  `wake` не ускоряет. Читатель под `trap_exit`: остановка ждёт конца пачки в пределах `shutdown`.
  Telemetry `[:es, :projection, :cycle]` на каждый цикл — `duration`, `events`, `attempt`; метки
  `projection`, `result`, при `:retry` — `error` (`ns/code`, модуль исключения, `exit`, `throw`).
  `watch_list/1` принимает опции дерева и отдаёт элементы `Core.Workers.PromEx` на читателей,
  `component: "es_projection:<name>"`; при `enabled: false` — пусто. У `Core.Helper.StartOpts`
  появились обязательные `list!/3` и `boolean!/3`. Нормы — `22-projections.md` («Дерево») и
  `17-otp-concurrency.md`: `watch_list` без элементов выключенного поддерева вместо `required:`,
  получатели `wake` в `Registry`, следующий тик — чистая функция.

  ```elixir
  defmodule MyApp.Projections do
    def opts do
      [projections: [AccountList.Projection]] ++ Application.fetch_env!(:my_app, __MODULE__)
    end
  end

  # MyApp.Application
  children = [MyApp.DAO, {Core.Es.Projection.Supervisor, MyApp.Projections.opts()}]

  # MyApp.PromEx.Workers
  def watch_list, do: Core.Es.Projection.Supervisor.watch_list(MyApp.Projections.opts())
  ```
- **Read-after-write: `Projection.await/3`.** После `:ok` usecase вызывающий ждёт, пока
  проекция обработает последнее событие потока агрегата, и читает read-модель уже с ним:
  `Projection.await(Agg, %Agg.ID{} = aggregate_id, timeout)` → `:ok | {:error, Error.t()}` у
  модуля проекции. `Agg` — модуль `<Aggregate>` любого вида с кодеком событий
  `<Aggregate>.Event.Codec` (по раскладке `docs/rules/app/13-repos.md` — сам агрегат): той же
  раскладкой проекция находит кодек модуля события. `await/3` генерирует `use Core.Es.Projection` — clause
  на каждый агрегат, чьи события есть в `events:`: голова — литерал агрегата и закрытый struct его
  ID, результат сужен до `:ok | {:error, %Core.Error{}}`. Агрегат не из `events:`, ID другого
  агрегата и невозможная clause по результату — предупреждение при сборке вызывающего; кодек,
  названный не `<Aggregate>.Event.Codec`, clause не получает. Прежняя форма
  `Core.Es.Projection.await(projection, aggregate, aggregate_id, timeout)` принимала модуль
  проекции и агрегат параметрами, хотя на месте вызова они всегда литералы, и сборка молчала: ID
  заказа при `Account` ждал поток `account` с чужим uuid, агрегат не из `events:` падал
  `FunctionClauseError` при исполнении. Она удалена: `await/3` сам зовёт реализацию ожидания
  `Core.Es.Projection.Await.run/5` (`@doc false`, звать её MUST NOT), и старый вызов даёт
  предупреждение `Core.Es.Projection.await/4 is undefined or private`. Макрос занимает в модуле
  проекции имя `await/3`. Цель — позиция последнего события потока на момент вызова: пустой поток
  или чекпоинт не ниже цели — `:ok`; строки чекпоинта нет, её версия ниже `version:` или чекпоинт
  ниже цели пересборки — сразу прикладная `:projection_rebuilding`, а не
  ожидание до таймаута; иначе ожидание до таймаута — прикладная `:projection_timeout`
  (`ns: :es`). Ответ приходит сразу после commit пачки на любой ноде: пачка с исходом
  `:processed`, включая старт пересборки, в своей транзакции шлёт `NOTIFY` в канал
  `core_es_checkpoint` с именем проекции, слушатель каждой ноды переводит уведомление в сигнал
  чекпоинта, а на своей ноде сигнал после commit шлёт и читатель; ожидающий, подписанный на сигнал
  до чтения цели, перечитывает чекпоинт тем же разбором исходов. Кластер Erlang не нужен, `append`
  в канал не шлёт. Имя канала и payload — протокол между нодами разных версий: их смена —
  ломающее изменение. При `notifications: false` пачки ноды `NOTIFY` не шлют — PostgreSQL берёт
  блокировку коммита и без слушателей, — и пачку такой ноды ожидающие других нод находят шагом.
  Уведомление, потерянное на разрыве соединения слушателя или в пулере, ожидание догоняет шагом:
  сломанный быстрый путь виден по `duration` `[:es, :projection, :await]` на уровне шагов, а не
  пачки (ADR-0013). Подписка — alias
  процесса: после ожидания при любом исходе она снимается, доставленные сигналы вычерпываются, и
  mailbox вызывающего — GenServer, LiveView — остаётся чистым. Страховка — опрос `es_checkpoints`
  шагами с удвоением от `await_min_ms` до `await_max_ms` дерева по расписанию от начала ожидания,
  сигналы шагов не сдвигают, а шаг позже таймаута не наступает; шаг — опция: короче шаг — быстрее
  ответ без сигнала, но чаще запросы к базе. Каждый шаг будит читателя проекции на своей ноде:
  пачка при `wake` после записи не видит событие, пока открыта более старая пишущая транзакция
  кластера, и без пробуждения читатель ждал бы до `poll_interval_ms`, а так подхватывает событие
  за шаг после её commit. Проекция в повторе чекпоинт не двигает, и ожидание идёт до таймаута.
  На время ожидания вызывающий связан с Registry дерева: остановка дерева посреди ожидания
  завершает вызывающего без `trap_exit`, а с `trap_exit` приносит `{:EXIT, _, _}`. `append`
  репозитория по-прежнему `:ok` и позицию не возвращает. Ошибки программиста: агрегат вне
  `events:` или ID другого агрегата — `FunctionClauseError`; вызов внутри транзакции —
  `ArgumentError`; дерево проекций не запущено — `RuntimeError`; проекция не из `projections:`
  дерева — `ArgumentError`.

  У `Core.Es.Projection.Supervisor` — опция `await: :poll | :inline`, по умолчанию `:poll`;
  `:inline` при `enabled: true` — `ArgumentError`. В тестовом дереве с `await: :inline` ожидание
  прогоняет проекцию до `:idle` в процессе теста с `batch_size` дерева и сверяет чекпоинт; любой
  другой исход — `RuntimeError` с исходом и именем проекции. Ожидание идёт в span'е
  `"await <имя>"` (`Core.Otel.Es.await/4`) внутри трейса вызывающего, `:projection_timeout` и
  `:projection_rebuilding` — `record_error/1`; telemetry `[:es, :projection, :await]` —
  `duration`; `projection`, `result: :ok | :timeout | :rebuilding`. Нормы — `22-projections.md`
  («Read-after-write»), `20-agreements.md` (`await` MUST NOT внутри `Transact.run`),
  `19-testing.md` (`await: :inline`), `21-observability.md` (span ожидания на call site); у
  потребителя — `app/15-web-api.md`: проекцию ждёт литеральный вызов в экшене или его `defp` с ID,
  суженным до `%Agg.ID{}` (ID из параметра без сужения сборка не сверяет), а хелпер, принимающий
  модуль проекции параметром, запрещён — через модуль-переменную сборка не проверяет ни агрегат,
  ни ID.

  ```elixir
  # config/test.exs
  config :my_app, MyApp.Projections, enabled: false, await: :inline

  # запись → ожидание проекции → чтение read-модели
  with :ok <- Accounts.Open.call(id, params, context),
       :ok <- AccountList.Projection.await(Account, id, 5_000) do
    AccountList.ReadRepo.get(id, :current, context)
  end

  # было — собиралось, ждало поток `account` с uuid заказа;
  # теперь — warning: Core.Es.Projection.await/4 is undefined or private
  Core.Es.Projection.await(AccountList.Projection, Account, order_id, 5_000)

  # стало — warning: incompatible types given to MyApp.Domain.<BC>.<Actor>.AccountList.Projection.await/3
  AccountList.Projection.await(Account, order_id, 5_000)
  ```
- **`Core.Es.ProjectionCase` — очистку `clear/0` проверяет библиотека.** Тест-модуль
  `use Core.Es.ProjectionCase, projection:, async: false` генерирует тест на golden-фикстурах
  событий — `<тип агрегата>/<текущий тег>.json` от корня `fixtures:` (по умолчанию
  `test/support/fixtures/events`), тип и тег берутся из кодека каждого модуля `events:`. Тест
  прогоняет `project/1` на всех фикстурах, находит записанные таблицы по статистике
  `pg_stat_xact_user_tables`, зовёт `clear/0` и требует пустоты каждой; ни одной таблицы — провал.
  Перечня таблиц нет ни у case, ни у `use Core.Es.Projection`: новая таблица проекции попадает под
  проверку сама. Нет фикстуры, в ней не текущий тег или она не грузится — провал теста с путями.
  Полноту `project/1` case не проверяет: первый тест — вызов на фикстуре каждого модуля с
  провалом только по `FunctionClauseError` самой `project/1` — удалён, её проверяет сборка
  проекции (пункт «Проекции»). Проверки идут в транзакции с откатом на своём sandbox checkout,
  case — `async: false`: `async: true` — `CompileError`, явный `async: false` требует
  `Credo.Check.Refactor.PassAsyncInTestCases`. Норма — `19-testing.md`, «Проекции».

  ```elixir
  # test/my_app/domain/<bc>/<actor>/account_list/projection_case_test.exs
  defmodule MyApp.Domain.<BC>.<Actor>.AccountList.ProjectionCaseTest do
    use Core.Es.ProjectionCase,
      projection: MyApp.Domain.<BC>.<Actor>.AccountList.Projection,
      async: false
  end
  ```
- **Процесс агрегата: `Core.Es.Aggregate.Process`.** Команда одного event-sourced агрегата — вызов
  `Agg.Process.execute(id, version, command, context, fun, opts)` → `:ok | {:error, Error.t()}`
  вместо тела usecase `get_decision` → `Agg.execute/2` → `append`: команды одного агрегата встают в очередь, а
  не конфликтуют, и поток не перечитывается целиком на каждую команду. Модуль
  `use Core.Es.Aggregate.Process, repo: Agg.Repo` генерирует `execute/6`, `child_spec/1` и
  `watch_list/1`; реализация `repo:` — `<Behaviour>.Pg`, как у `Core.Config.repo!/1`. Состояние →
  `Agg.execute/2` → `append` → `fun.(events)` идут одной транзакцией `Core.Config.dao/0`: колбэк —
  сопутствующие записи (Oban, `DAO`) под ограничениями `Transact.run`, его `{:error, _}` откатывает
  и события, а возврат вне `:ok | {:error, _}` — `CaseClauseError` до commit.
  `:version_mismatch` из `append` при `:current` — повтор новой транзакцией до `retries:` с `debug`
  на повтор, исчерпание — `warning` `type= aggregate_id= retries=` и ошибка вызывающему;
  `%Version{}` мимо головы непустого потока — `:version_mismatch` без повтора; на пустом потоке
  решение идёт через `get_decision` репозитория — ошибка `decide`, если он команду отклоняет, и
  `:version_mismatch` с `actual: nil`, если принимает, в том числе без событий, тоже без повтора.
  Опции старта: `enabled:` обязательна, `retries:` 3, `idle_timeout:` 60 000 мс.
  - `enabled: true` — `Supervisor` под именем модуля процесса из `Registry` и `DynamicSupervisor`
    (имена `<Agg.Process>.Registry` и `<Agg.Process>.Supervisor`), `info` и отметка в
    `:persistent_term`. Команды агрегата идут по одной в его процесс на id (`restart: :temporary`,
    единственность — на ноду): он стартует в первой команде без запросов, решает через
    `get_decision`, дальше дочитывает хвост `refresh` от закэшированного заведённого агрегата и
    уходит по `idle_timeout:` без записи снапшота. Корректность по-прежнему держат проверки `append`: второй процесс того же
    агрегата и запись в обход процесса штатны.
  - Колбэк исполняется в процессе на id; на время команды туда ставятся OTel-контекст и
    `Logger.metadata()` вызывающего, а `:shadow_copy` в `context` заменяется таблицей `Repo.Sc`
    процесса — приватная таблица вызывающего ему недоступна, поэтому `context`, пойманный колбэком
    из замыкания, с `Repo.Sc` не работает.
  - `timeout:` (5 000 мс) — дедлайн: команда, простоявшая в очереди до него, отбрасывается до
    транзакции, дедлайн, истёкший до commit, откатывает транзакцию, а попытка после дедлайна не
    идёт — повтор после отказа записи обрывается, не читая и не записывая. Истечение и падение
    процесса, в том числе `raise` в `decide` / `evolve` / колбэке, — exit вызывающему; `:noproc` —
    старт и один повтор вызова.
  - `enabled: false` — `:ignore`, `info` и отметка, команда исполняется в вызывающем процессе.

  Вызов внутри транзакции — `ArgumentError`, нет отметки старта — `RuntimeError`. Span
  `"execute <тип>"` (`Core.Otel.Es.execute/4`) — в трейсе вызывающего и охватывает ожидание в
  очереди, выход из неё — span event `dequeued` (новая `Core.Otel.add_event/2`); атрибуты
  `core.es.aggregate.type` / `.id`, `core.es.command`, `core.es.execute.mode`, `core.es.retries`,
  прикладная ошибка — `record_error/1`. Telemetry `[:es, :aggregate, :process, :execute]` —
  `duration`, `queue`, `retries`; `type`, `mode: :process | :inline`,
  `result: :ok | :version_mismatch | :error | :exit`; на процесс на id —
  `[:es, :aggregate, :process, :start]` и `:stop` с `reason: :idle | :error`. `watch_list(opts)` —
  верхний супервизор, `component: "es_aggregate_process:<тип>"`; при `enabled: false` — `[]`. Нормы
  — `13-repos.md` («Процесс агрегата»: MAY для команды одного агрегата, несколько агрегатов — MUST
  usecase → repo), `20-agreements.md` (`execute` MUST NOT внутри `Transact.run`, повтор на
  `debug`), `21-observability.md` (span команды у вызывающего), `19-testing.md` (`enabled: false`
  в тестах потребителя, shared mode sandbox у процессов, стартующих внутри вызова).

  Результат `execute/4..6` сужен до `:ok | {:error, _}`: clause `{:ok, state}` по нему —
  предупреждение при сборке. Команду другого агрегата сборка не ловит — процесс не видит
  `decide/2` агрегата.

  ```elixir
  defmodule MyApp.Domain.<BC>.Common.Account.Process do
    use Core.Es.Aggregate.Process,
      repo: MyApp.Domain.<BC>.Common.Account.Repo
  end

  # MyApp.Application; config/test.exs — enabled: false
  children = [MyApp.DAO, {Account.Process, Application.fetch_env!(:my_app, Account.Process)}]

  # MyApp.PromEx.Workers — те же опции, что у элемента дерева
  def watch_list, do: Account.Process.watch_list(Application.fetch_env!(:my_app, Account.Process))

  # было — usecase: Transact.run с get → Account.execute/2 → append
  # стало
  Account.Process.execute(id, :current, command, context, &Notifications.enqueue(&1, context))
  ```
- **Метрики event sourcing: `Core.Es.PromEx`.** Один PromEx-плагин на всю область: восстановление
  агрегата, снапшоты, проекции и процессы агрегата читают общие таблицы одного `Core.Config.dao/0`,
  и дежурный видит их на одном дашборде. Event-метрики строятся всегда — по telemetry
  `[:es, …]`: восстановление агрегата (`es_aggregate_load_total{type,op,result}`, длительность и
  распределение длины свёрнутого хвоста `es_aggregate_fold_events{type,snapshot}` — для выбора
  `every:`), запись снапшота (`es_snapshot_write_*`), цикл проекции
  (`es_projection_cycles_total{projection,result}`, `es_projection_duration_*`,
  `es_projection_events_total`, `es_projection_retry_total{projection,error}`), ожидание проекции
  (`es_projection_await_*`) и процесс агрегата (`es_aggregate_process_execute_*` с очередью и
  повторами, `start` / `stop`). Polling-группы — по MFA и под `Core.PromEx.Safe`:
  - `projections:` — провайдер опций дерева `Core.Es.Projection.Supervisor`, тот же, что у
    элемента дерева: отставание `es_projection_lag_seconds` — возраст первого необработанного
    события типов проекции (`LIMIT 1` на тип; строки чекпоинта нет или её версия ниже
    `version:` — от начала истории), `es_projection_rebuilding`, `es_projection_outdated` (версия
    строки выше `version:` на этой ноде) и `es_checkpoint_orphan{name}` (строка без проекции в
    списке ноды);
  - `processes:` — провайдер списка модулей `use Core.Es.Aggregate.Process`:
    `es_aggregate_processes{type}`.

  Рекомендованные алерты `EsProjectionRetrying`, `EsProjectionLagging`, `EsProjectionRebuildLong` и
  `EsProjectionOutdated` с PromQL — `22-projections.md`, «Эксплуатация»; пороги выбирает приложение.

  ```elixir
  # MyApp.PromEx
  def plugins do
    [
      {Core.Es.PromEx,
       poll_rate: 5_000,
       projections: {MyApp.Projections, :opts, []},
       processes: {MyApp.PromEx.Es, :processes, []}}
    ]
  end

  # MyApp.PromEx.Es
  def processes, do: [MyApp.Domain.<BC>.Common.Account.Process]
  ```
- **Резерв изменяемого уникального ключа event-sourced агрегата: `Core.Es.KeyReservation` и
  таблица `es_key_reservations`.** Неизменяемый ключ задаёт id потока (`Core.Prim.UUID, version:
  5`), а изменяемый (логин, название роли) библиотека не покрывала: уникального индекса по
  состоянию у event-sourced агрегата нет, и приложение держало свою таблицу, behaviour и вызов
  синхронизации в каждом usecase до `append` — забытый на новом пути записи вызов молча пропускал
  дубль, а процесс агрегата такой агрегат не писал вовсе. Теперь модуль ключа `use
  Core.Es.KeyReservation, scope:, event:, id:, code:` отображает события агрегата на резерв —
  `reservation/1` → `{:reserve, value} | :release | :keep` — и задаёт каноническую форму ключа
  `to_key/1` → строка или список частей (строка равна списку из одной части); генерируется
  `find(value, context)` → `%Agg.ID{} | nil`. Резервы ставит, переносит и снимает `append`
  репозитория с `key_reservations:` («Изменения контракта макросов») — на любом пути записи, в
  том числе `Agg.Process.execute`. У агрегата в области один ключ; ключ другого агрегата — отказ
  `errors.domain(behaviour, code, %{scope: scope})` без значения ключа в `detail`. DDL — отдельный
  модуль `Core.Es.KeyReservation.Migration`: потребитель заводит делегирующую миграцию, как для
  `Core.Es.Migration`. Мотивация, отвергнутые варианты и цена —
  `docs/adr/0018-mutable-key-reservation.md`; нормы — `13-repos.md`, «Резервы ключей», и
  `app/13-repos.md`, «Уникальность без индекса состояния»; в ярусе потребителя также код отказа в
  каталоге агрегата (`app/12-errors.md`) и таблица в «Таблицах библиотеки» (`app/18-migrations.md`).
  Владелец резерва — `aggregate_id` без типа агрегата: агрегаты разных видов с общим
  идентификатором из ключа в одной области делят один резерв. Каждый модуль ключа MUST иметь свой
  тест (`19-testing.md`, «Резерв ключа»): сборка видит наличие clause `reservation/1`, но не её
  исход, а каноническую форму `to_key/1` не видит вовсе, и usecase-тест её не ловит — обе стороны
  сравнения идут через тот же `to_key/1`. Требование уникального значения ключа в `async: true`
  распространено на общую обвязку (`MyAppWeb.ConnCase`, фикстуры): литерал в ней делит одну строку
  резерва на все async-модули и сериализует их.

  ```elixir
  # было — своя таблица unique_keys и синхронизация в каждом usecase между get и append
  with {:ok, user} <- @repo.get(id, version, context),
       {:ok, {events, changed}} <- User.execute(user, command),
       :ok <- User.LoginKey.sync(events, changed, context),
       do: @repo.append(events, context)

  # стало — модуль ключа и опция репозитория, usecase резерв не зовёт
  defmodule MyApp.Domain.<BC>.Common.User.LoginKey do
    use Core.Es.KeyReservation,
      scope: "user.login",
      event: User.Event,
      id: User.ID,
      code: :login_taken

    @impl true
    def reservation(%Event.Created{payload: payload}), do: {:reserve, payload.login}
    def reservation(%Event.LoginChanged{payload: payload}), do: {:reserve, payload.login}
    def reservation(%Event.Blocked{}), do: :keep
    def reservation(%Event.Deleted{}), do: :release

    @impl true
    def to_key(%User.Login{} = login), do: User.Login.value(login)
  end

  use Core.Es.Aggregate.Repo.Pg,
    # ...
    outbox: User.Outbox,
    key_reservations: [User.LoginKey]

  # миграция приложения: таблица библиотеки и перенос прежних резервов до первой записи нового кода;
  # у агрегата в области один ключ — лишние строки unique_keys агрегата убираются до переноса
  def up do
    Core.Es.KeyReservation.Migration.up()

    execute """
    INSERT INTO es_key_reservations (scope, key, aggregate_id)
    SELECT scope, ARRAY[key], aggregate_id FROM unique_keys
    """

    drop table(:unique_keys)
  end
  ```

### Изменения контракта макросов

- **`use Core.Es.Event` занимает в модуле события имя `draft/1` (с нагрузкой) или `draft/0` (без
  неё), `use Core.Es.Event.Codec` в кодеке агрегата — имена функций-проверок нагрузки.** `draft` —
  конструктор черновика события (пункт «Event-sourced агрегат» в разделе «Новое»). Своя функция с
  этим именем и арностью в модуле события сталкивается с генерируемой: её нужно переименовать.
  В кодеке занятыми стали `@es_use_line` и имена
  `"dump_payload/2 принимает <Event>"/2` и `"load_payload/3 отдаёт нагрузку <Payload>"/3` (пункт
  «`Core.Es.Event.Codec`: колбэки вместо приватных клоуз» в разделе «Ломающие изменения контракта»).
- **Bang-конструкторы Prim и `Core.Version.new/0` возвращают известный компилятору struct.**
  `new!/1` у `use Core.Prim.*`, `new/0` у `Prim.UUID`, `now!/0` у `Prim.DateTime` и
  `Core.Version.new/0` выводились как `dynamic()`: `Core.Result.unwrap!/1` прятал тип, и ID из
  `Role.ID.new()` молча проходил в функцию с `%User.ID{}` в голове, а опечатка в поле результата
  падала `KeyError` при исполнении. Теперь они делают `raise Core.Exc` сами — исход при исполнении
  прежний, а сборка с `--warnings-as-errors` падает там, где ошибка была всегда. Правится вызов, а
  не предупреждение.

  ```elixir
  def get(%User.ID{} = id, %Context{} = context), do: @repo.get(id, context)

  # было — собиралось и падало FunctionClauseError при исполнении;
  # стало — warning: incompatible types given to get/2
  get(Role.ID.new(), context)
  ```
- **Реализация репозитория выводится из имени behaviour.** `Core.Config.repo!/1` резолвит
  `<Behaviour>` → `<Behaviour>.Pg`, если в app-env потребителя не задано другое; тот же
  дефолт у `Core.Config.outbox_repo/0`. Из `config/config.exs` уходит по строке на каждый
  репозиторий, включая обязательную прежде
  `config :core, Core.Outbox.Repo, Core.Outbox.Repo.Pg` — старые ключи продолжают работать
  и нужны только при подмене реализации. Call site переводится на
  `@repo Config.repo!(Behaviour)`: прямой `Application.compile_env!/2` на доменный
  behaviour стал нарушением свода (`13-repos.md`, «DI»). Модуль-реализация проверяется на
  компиляции — отсутствие даёт `CompileError`, а не `UndefinedFunctionError` на первом
  вызове, ценой ребра call site → реализация в графе компиляции. `otp_app` теперь читает
  любой call site, поэтому он обязан лежать в `config.exs`, а не в `runtime.exs`.
  Мотивация, отвергнутые варианты и цена — `docs/adr/0006-repo-impl-resolved-by-convention.md`.
- **`Repo.Pg.StateStored` больше не читает конфигурацию на компиляции.** Реализация outbox
  резолвится вызовом `Core.Config.outbox_repo/0` в момент flush; атрибут `@es_outbox_repo` снят.
  Доступ к app-env потребителя целиком
  сжат в `Core.Config`, и главный инвариант из `10-architecture.md` проверяется линтером
  `make boundary-check` (`scripts/boundary_lint.exs`), а не грепом на ревью. Тот же скрипт
  проверяет и сторону потребителя — `boundary_lint.exs --consumer lib test` ловит прямой
  `compile_env` на модуль-behaviour; потребитель зовёт его из `deps/core/scripts/`.
- **`codec:` и `repo:` без явной опции резолвятся в рантайме.** `Es.Outbox`, `Repo.Pg` и
  `Repo.Pg.StateStored` больше не читают
  `Core.Config` в момент разворачивания макроса — как это уже делал `Repo.Pg.Schema`.
  Потребитель, задающий `dao:` / `codec:` в `runtime.exs`, компилируется без обходных
  путей; поведение при явно заданной опции не изменилось.
- **Снятые атрибуты макросов.** `Es.Outbox` больше не занимает `@es_codec`: вместо него
  генерируется приватная `es_codec/0`. Правка нужна только тому, кто ссылался на этот атрибут
  из собственного кода модуля.
- **`Core.Guard.is_enum/2` / `in_enum/3` регистрируют исходник enum-модуля как
  `@external_resource` каллера.** Значения инлайнятся в guard литералом, а компилятор этой связи
  не видит: `Code.ensure_compiled/1` даёт максимум export-ребро, и правка `values:` не пересобрала
  бы модуль с guard — тот остался бы на старом множестве. Следствие для потребителя: enum,
  используемый в guard, MUST компилироваться на той же машине, что и каллер (сборка
  с `+deterministic` теряет `:source`, и инкрементальная пересборка каллера не гарантирована).
- **`Core.Es.Event.Codec`: обязательная опция `type:` — тип агрегата.** Wire-имя агрегата и первая
  часть адреса потока событий — подготовка к общей таблице событий, где тип станет колонкой.
  Формат — как у тега (непустая строка); кодек без `type:` — `CompileError`. Конверт события не
  меняется, с префиксом тегов `type:` не сверяется — записанные теги неизменяемы.
  `use Core.Codec.Facade` отказывает в компиляции, если у двух кодеков событий среди `plugins:`
  один `type:`, и называет оба кодека.

  ```elixir
  # было
  use Es.Event.Codec,
    event: User.Event,
    tags: @tag_by_mod

  # стало
  use Es.Event.Codec,
    event: User.Event,
    type: "user",
    tags: @tag_by_mod
  ```
- **`Core.Repo.Pg.Es` → `Core.Repo.Pg.StateStored`; `event_repo:` → обязательная `event_codec:`.**
  Имя `Repo.Pg.Es` читалось как репозиторий event-sourced агрегата, а builder пишет строку
  state-stored агрегата и его события в общую таблицу (пункт про `es_events` в «Ломающих
  изменениях контракта»). `event_codec:` — кодек событий агрегата: его `type:` задаёт поток; DI
  репозитория событий через `Core.Config.repo!/1` ушёл вместе с `event_repo:`. `id:` стала
  обязательной. Сверки на компиляции — `CompileError`: `event_codec:` не кодек событий с `type:`;
  Prim агрегата кодека (новая интроспекция `__es_aggregate_id__/0`) не равен `id:`; событие
  `outbox:` (новая интроспекция `Core.Es.Outbox.__es_event__/0`) не равно семейству кодека; в
  `errors:` нет clause `:version_mismatch`. Макрос занимает `@es_event_codec` вместо
  `@es_event_repo` и имя `page_stream/4` — страница потока агрегата (пункт про `es_events`).

  ```elixir
  # было
  use Repo.Pg.Es,
    # ...
    id: Role.ID,
    event_repo: Role.Event.Repo,
    outbox: Role.Outbox

  # стало
  use Repo.Pg.StateStored,
    # ...
    id: Role.ID,
    event_codec: Role.Event.Codec,
    outbox: Role.Outbox
  ```
- **`Core.Prim.UUID`: `version: 5` — идентификатор из ключа, опции `namespace:` и `scope:`.**
  Id потока из неизменяемого ключа (`app/13-repos.md`, «Уникальность без индекса состояния»)
  приложению приходилось считать самому: свой модуль с транзитивной `:uuid` и Prim с `version: 7,
  check_version: false` — проверка версии на разборе снята, а `new/0` генерировал v7, которой у
  настоящих id не бывает. Теперь `version: 5` требует `namespace:` (UUID-строка) и `scope:` (область
  ключа, непустая строка); при других версиях обе опции — `CompileError`. Id — вложенный UUIDv5:
  `uuid5(namespace, scope)`, затем `uuid5(acc, part)` на каждую часть ключа; строка — ключ из одной
  части. Приложение, считавшее id по этой схеме, при переводе id потоков не меняет. `new/0` у такого
  Prim не генерируется: вместо него приватный `from_key/1` (строка или непустой список строк),
  который зовёт публичный `from_<key>` модуля. Prim без `from_<key>` не собирается с
  `--warnings-as-errors` (`from_key/1` не используется), своя функция `from_key/1` в модуле
  сталкивается с генерируемой. `check_version: false` при `version: 5` допустим — агрегат,
  переходящий на идентификатор из ключа, разбирает прежние случайные id. Мотивация, отвергнутые
  варианты и цена — `docs/adr/0017-stream-id-from-key.md`.

  ```elixir
  # было — свой модуль схемы, проверка версии снята, пробы в тестах через new/0
  defmodule MyApp.StreamID do
    @namespace "1b0f8f5e-8a54-4a7c-9a2b-3f6d2c8e5a11"

    def uuid(scope, parts), do: Enum.reduce(parts, UUID.uuid5(@namespace, scope), &UUID.uuid5(&2, &1))
  end

  use Core.Prim.UUID,
    name: first_line(@moduledoc),
    version: 7,
    check_version: false

  def from_number(number), do: new!(MyApp.StreamID.uuid("delivery", [number]))

  id = Delivery.ID.new()

  # стало — namespace из функции приложения, пробы — from_<key> от уникального ключа
  defmodule MyApp.StreamID do
    def namespace, do: "1b0f8f5e-8a54-4a7c-9a2b-3f6d2c8e5a11"
  end

  use Core.Prim.UUID,
    name: first_line(@moduledoc),
    version: 5,
    namespace: MyApp.StreamID.namespace(),
    scope: "delivery"

  def from_number(number), do: from_key(number)

  id = Delivery.ID.from_number("DLV-#{System.unique_integer([:positive])}")
  ```
- **`use Core.Es.Aggregate.Repo.Pg`: опция `key_reservations:` — модули ключа агрегата.**
  Резерв изменяемого ключа (пункт «Резерв изменяемого уникального ключа» в разделе «Новое»)
  встроен в `append`, а не в usecase: запись идёт события → резервы → outbox одной транзакцией, и
  конкурентная команда того же потока получает `:version_mismatch`, до резервов не доходя. Сборка
  сверяет модули ключа с репозиторием — `CompileError`: не список модулей ключа, событие модуля
  ключа не равно семейству кодека, его `id:` не равен `id:` репозитория, в `errors:` нет clause его
  `code:`, область повторяется. Полноту `reservation/1` проверяет вывод типов: на каждое событие
  кодека макрос генерирует функцию-проверку `"reservation/1 принимает <Event>"/1` — нет clause
  или опечатка в поле несуженной нагрузки дают предупреждение на строке `use`. `code:
  :version_mismatch` у модуля ключа — `CompileError`: процесс агрегата повторял бы отказ как
  конфликт записи. Без опции
  репозиторий прежний; с ней репозиторий зависит от таблицы `es_key_reservations` — без миграции
  `Core.Es.KeyReservation.Migration` запись падает. Каталог `errors:` получает clause `code:`
  каждого модуля ключа:

  ```elixir
  # было
  use Core.Es.Aggregate.Repo.Pg,
    # ...
    outbox: User.Outbox

  # стало
  use Core.Es.Aggregate.Repo.Pg,
    # ...
    outbox: User.Outbox,
    key_reservations: [User.LoginKey]

  # User.Errors
  def domain(module, :login_taken = code, detail, message),
    do: Error.domain(module, code: code, ns: ns(), message: message || "Логин занят", detail: detail)
  ```

## 0.1.0

Первый выпуск: библиотека выделена из приложения, внутри которого жила как
namespace `<App>.Core.*`.

### Изменения контракта относительно встроенной версии

- **Namespace.** `<App>.Core.*` → `Core.*`.
- **Конфигурация переехала под `:core`.** Было `config :my_app, MyApp.Core, dao:, codec:, tz:`
  — стало `config :core, dao:, codec:, tz:`. То же для `Core.Outbox`, `Core.Outbox.Repo`,
  `Core.Security.Secret`.
- **`otp_app` больше не выводится из `Mix.Project`,** а задаётся явно:
  `config :core, otp_app: :my_app`. Он нужен только для резолва DI-ключей доменных
  репозиториев в `use Core.Repo.Pg.Es` — это единственное обращение библиотеки
  к конфигурации не под `:core`.
- **Префикс telemetry-событий вынесен в `telemetry_prefix`** (дефолт `[otp_app()]`)
  и резолвится в рантайме, а не на этапе компиляции. Чтобы сохранить имена метрик
  при переезде, задайте его явно.
- **`codec:` у `Core.Repo.Pg.Schema` резолвится лениво.** Без явной опции фасад берётся
  из `Core.Config.codec()` в рантайме: библиотека компилируется раньше конфигурации
  приложения, поэтому требовать конфиг на этапе компиляции нельзя.
- **`Core.Config.validate!/0`** — новая проверка конфигурации для вызова из `start/2`.
- **Клиенты брокеров стали опциональными зависимостями.** `rabbitmq_stream` и `klife`
  объявлены `optional: true`; `Core.Mq.Stream.{Connection,Reader}` и `Core.Mq.Kafka.Writer`
  компилируются только у тех потребителей, кто объявил соответствующий клиент. Приложению
  с одним брокером больше не нужно тянуть второй (в случае `klife` — вместе с NIF-пакетами
  `crc32cer` / `snappyer`). `Core.Mq.Stream.ensure_available!/0` и
  `Core.Mq.Kafka.ensure_available!/0` — проверки на старте для тех, кто адаптер использует:
  отличают «клиента нет в deps» от «клиент есть, но `core` собран без него»
  (`mix deps.compile core --force`).
- **Boundary-декларация удалена.** Инвариант «Core не знает про домен, приложение
  и web» теперь обеспечен границей OTP-приложений, а не аннотацией.

Инструкция по переводу приложения — в `README.md`.
