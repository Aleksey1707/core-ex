# Репозитории

- **Область.** `lib/core/repo/**`, `lib/core/es/**`; у потребителя — `<aggregate>/repo*`,
  `read_repo*`, `view.ex`, Ecto-схемы и Specs.
- **Читать перед.** Новым репозиторием, Ecto-схемой или View; правкой `use Repo.Pg` /
  `Repo.Pg.StateStored` / `Es.Aggregate.Repo.Pg`, `constraint_errors`, `default_filters`,
  `key_reservations:`; разделением read- и write-пути.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Слои и пути

| Слой | Пример модуля | Роль |
|---|---|---|
| Behaviour | `<BC>.<Aggregate>.Repo` | `@callback` API; без SQL |
| Pg impl | `<BC>.<Aggregate>.Repo.Pg` | PostgreSQL-реализация |
| Schema | `<Aggregate>.Schema` / `<ReadModel>.Schema` (+ `<Aggregate>.<Child>.Schema`) | каноническая Ecto schema таблицы; state-stored write — `to_entity`/`to_model` (+ bang), read — `to_view` у `ReadRepo`; узкая read-only — `<ReadModel>.ReadRepo.Pg.Schema` |
| View | `<ReadModel>.View` (+ вложенный `.Codec`) | read-модель: примитивные значения + dump-only кодек |
| Specs | `<Aggregate>.Specs` / `<ReadModel>.Specs` (+ `Repo.Pg.Specs` и локальные `*.ReadRepo.Pg.Specs` при отличии) | `dynamic` / `from` query fragments |
| Core | `Core.Repo`, `Core.Repo.Pg`, `Core.Repo.Pg.Children`, `Core.Repo.Sc` | генерация behaviour; generic CRUD; синхронизация дочерних строк; shadow copy |
| Core (ES) | `Core.Repo.Pg.StateStored`, `Core.Es.Aggregate.Repo`, `Core.Es.Aggregate.Repo.Pg`, `Core.Es.Aggregate.Process`, `Core.Repo.Pg.Schema`, `Core.Es.Store`, `Core.Es.Projection` | write-репо state-stored агрегата; behaviour и write-репо event-sourced агрегата; команда event-sourced агрегата; производные функции схемы; хранилище событий; проекция read-модели |

Раскладка этих модулей у потребителя — где лежат репозиторий, схема, Specs, View, `Outbox`,
процесс агрегата и проекция, — `deps/core/docs/rules/app/13-repos.md`, «Раскладка»; алиас
репозитория агрегата — `deps/core/docs/rules/app/20-agreements.md`, «Алиасы приложения».

## Read/Write репозитории

Наименование:

| Вид | Модуль | Файл |
|---|---|---|
| Запись | `<Aggregate>.Repo` | `<aggregate>/repo.ex` |
| Чтение | `<ReadModel>.ReadRepo` (по умолчанию `<Aggregate>.ReadRepo`) | `<read_model>/read_repo.ex` |

### Write (`<Aggregate>.Repo`)

Содержит то, что нужно **изменяющему usecase**:

- `get` / `get!` — load одного агрегата перед mutate (`shadow_copy?: true` при необходимости).
- `insert` / `update` / `save` / `delete`.
- Опционально `list` / `find_many` / `get_many`, если изменяющий usecase мутирует **множество**
  агрегатов сразу (bulk: загрузить пачку → замутировать каждый → сохранить). Критерий: метод —
  источник данных для `mutate`, а не отдача наружу (HTTP/презентер). Загрузка пачки и её
  сохранение — в теле одной функции (см. «Load/save агрегата — в одной функции» в
  `20-agreements.md`).

- Кастомный `get_by_*` (резолв alternate key — `owner_id`, `login`, `external_id`) MUST принимать
  `version` (`%Version{} | :current`) и проверять её сам. Иначе call site вынужден делать второй
  `get(id, version)` — два SELECT ради одной проверки. Тело — один вызов `Repo.Pg.get_by/6`
  (`read_scope` + фильтр → `not_found` → `version_error` → capture):

  ```elixir
  @impl true
  def get_by_name(%Agg.Name{} = name, version, %Context{} = context, opts \\ [])
      when is_version(version) and is_list(opts) do
    Repo.Pg.get_by(@pg, Specs.by_name(name), name, version, context, opts)
  end
  ```

Обычно **не** входят: `count` / `page` / `exists?` / `exists_all?` — это отдача наружу, место в
ReadRepo.

### Read (`<Aggregate>.ReadRepo`)

- `use Core.Repo, only: :read, view: <Aggregate>.View` — read-репо отдаёт **представление**, не
  агрегат.
- `shadow_copy?: false` в `Repo.Pg` (не участвует в optimistic-lock цепочке изменяющих usecases);
  `to_view:` вместе с `shadow_copy?: true` — `CompileError`: эталон в `Repo.Sc` — механизм
  write-пути, а `Repo.Sc.put/2` требует `id`, которого у представления может не быть.
- Декодер строки — `to_view:` (захват функции арности 1); `to_model:` read-репо не нужен.
  `to_view/1` остаётся у своего `ReadRepo`.
- Каноническая Ecto-схема принадлежит таблице и её форме строки: одна таблица и одна форма
  строки — одна `<ReadModel>.Schema` (у state-stored агрегата с чтением своей таблицы —
  `<Aggregate>.Schema`). При совпадении таблицы, набора колонок, типов/`Ecto.Enum`-значений и
  маппинга write `Repo.Pg` и `ReadRepo` MUST использовать одну каноническую схему; вторая
  идентичная Ecto-схема, в том числе `Repo.Pg.Schema`, MUST NOT. `to_view/1` остаётся у своего
  `ReadRepo.Pg`, read-путь строку через Prim не валидирует. Узкая read-only
  `<ReadModel>.ReadRepo.Pg.Schema` заводится при поднаборе колонок, другой форме строки, другом
  маппинге или независимости от полной read-модели; схема другой read-модели/контекста как своя
  MUST NOT.
- Общие `Specs` принадлежат владельцу схемы/таблицы: `base_query`, предикаты, фильтры и ACL
  живут у него и используются write- и read-репозиториями; одинаковые фрагменты композируются, не
  копируются. `Repo.Pg.Specs` допустимы только при реальном write-отличии запроса, локальные
  `Specs` `ReadRepo` содержат только его уникальные фильтры, сортировки, `select` или `Specs`
  узкой схемы; одинаковый предикат, `base_query` и `default/1` ACL MUST NOT. Раскладка и
  исключения — `deps/core/docs/rules/app/13-repos.md`, «Read-модель», «Specs».
- Исключения — `.Cached` (фасад без своих `Specs`/схемы), read-модель без таблицы (без
  Ecto-схемы), состояние на версии (`Core.Es.Aggregate.ReadRepo`/`.Pg`) и ручной `ReadRepo`;
  вложенная read-only схема своего контекста — `deps/core/docs/rules/app/13-repos.md`,
  «Read-модель».
- Читающие usecases (`get`/`list`/`page`, HTTP GET) вызывают **ReadRepo**.
- Выборка с фильтром — кастомный метод ReadRepo над `Repo.Pg.list_by/4` (вся выборка) или
  `Repo.Pg.page_by/6` (страница). Фильтр у обоих один — `dynamic` из `Specs`, добавляемый к
  `read_scope`; `total` страницы считается по тому же фильтру. Свой `count` рядом с `list_by` ради
  страницы — SHOULD NOT: второй запрос с копией фильтра расходится с выборкой при первой правке.

  ```elixir
  # плохо — своя страница и свой count: фильтр скопирован, правка одного не дойдёт до другого,
  # а default_filters не применены вовсе
  items = DAO.all(from(v in Schema, where: v.title == ^title, limit: ^limit, offset: ^offset))
  total = DAO.aggregate(from(v in Schema, where: v.title == ^title), :count)

  # хорошо — выборка и total по одному фильтру
  @impl true
  def page_by_title(%Agg.Title{} = title, limit, offset, %Context{} = context, opts \\ []),
    do: Repo.Pg.page_by(@pg, Specs.by_title(title), limit, offset, context, opts)
  ```
- Изменяющие usecases вызывают **Repo** (в т.ч. internal `get` перед мутацией — это часть
  изменяющего usecase, а не чтение через ReadRepo).
- Изменяющий фоновый прогон (уборка, пересчёт по расписанию) MAY выбирать кандидатов через ReadRepo,
  если в мутацию уходят только id и версия, а каждый кандидат читается и сохраняется отдельным
  load/save в одной функции (`20-agreements.md`, «Load/save агрегата»). Пачка через Repo осела бы
  эталоном в `Repo.Sc` на всё задание, а чтение по версии отсекает кандидата, изменённого после
  выборки. Сам View в мутацию не уходит — «View (read-модель)».

  ```elixir
  # плохо — агрегат собран из View: запись по копии, прочитанной до начала прогона
  for view <- @read_repo.list_expired(at, context), do: @repo.save(to_aggregate(view), context)

  # хорошо — в мутацию уходят id и версия, кандидата читает и сохраняет одна функция
  for %View{id: id, version: version} <- @read_repo.list_expired(at, context),
      do: archive(id, version, at, context)

  defp archive(id, version, at, context) do
    Transact.run(DAO, fn ->
      with {:ok, id} <- Agg.ID.new(id),
           {:ok, version} <- Version.new(version),
           {:ok, agg} <- @repo.get(id, version, context),
           {:ok, agg} <- Agg.archive(agg, at),
           {:ok, _saved} <- @repo.save(agg, context),
           do: :ok
    end)
  end
  ```

Кеш — только на ReadRepo; см. `deps/core/docs/rules/app/16-caching.md`.

## View (read-модель)

Write-репозиторий работает с **агрегатом** на доменных Prim, read-репозиторий — с
**представлением** (View): структурой из примитивных значений.

View объявляется билдером `Core.View`: одна декларация полей порождает и структуру, и её
dump-only кодек.

```elixir
defmodule Project.Domain.<BC>.<Aggregate>.View do
  @moduledoc """
  Представление <Aggregate> для read-пути
  """

  alias Project.Domain.<BC>.<Aggregate>

  use Core.View,
    fields: [
      id: [prim: <Aggregate>.ID],
      name: [prim: <Aggregate>.Name],
      status: [enum: <Aggregate>.Status],
      version: [type: :pos_integer],
      snapshot: [jsonb: <Other>.Snapshot],
      stages: [list: [form: :stage]],
      created_at: [prim: <Aggregate>.CreatedAt],
      closed_at: [prim: <Aggregate>.ClosedAt, optional: true]
    ],
    forms: [
      stage: [
        code: [prim: <Aggregate>.Stage.Code],
        started_at: [prim: <Aggregate>.Stage.StartedAt, optional: true]
      ]
    ]
end
```

Виды полей: `prim:` (Prim-модуль), `enum:`, `type:` (`:string` / `:boolean` / `:integer` /
`:pos_integer` / `:non_neg_integer` / `:map`), `view:` (вложенный View), `form:` (именованная
map-форма из `forms:`), `list:`, `set:` (множество: `MapSet` в struct, наружу — список по
JSON-кодировке wire элемента), `map:` (словарь `[key:, value:]`: map с ключами вида в struct,
наружу — объект; ключ — вид с wire-строкой, ADR-0091), `jsonb:` (модуль типа плагина или
`{Модуль, :функция}` спеки `Core.Codec.Redump`); когда jsonb объявляется `type: :map`, а когда
`jsonb:` — «jsonb-нагрузка на read-пути»;
`optional: true` выводит поле из `@enforce_keys` и добавляет `| nil` в тип.

Правила:

- Поле объявляется **тем Prim, которым оно живёт в домене**. Prim задаёт тип поля и его wire-формат
  (`Codec.Helper.dump_raw/3`: значение приводится к этому Prim с его kind, tz и precision, и
  дампится как обычный Prim) — но в структуру не попадает. Поэтому read-путь не может разойтись с
  агрегатным, а поле, добавленное в структуру, не может остаться недампленным: и то и другое
  порождает одна строка декларации.
- Поля — **только** примитивные значения и атомы `Core.Enum`. Prim во View — **MUST NOT**:
  read-путь не валидирует, а `Prim.new/1` на строке из БД поднял бы доменную ошибку там,
  где обработать её нечем (страница списка не должна падать из-за одной строки).
- Sensitive Prim в декларации — `CompileError`: чувствительному значению не место в
  read-модели. Prim с кастомным kind — тоже (типизировать нечем; поле объявляется `type:`).
  `Prim.Compose` типизируется по kind своего leaf-примитива (`Prim.leaf/1`): композит над
  приводимой базой даёт тот же тип поля, что и сама база, даже со своим `kind:`, — как в
  `Codec.coercible?/1`; композит над базой с кастомным kind — `CompileError`.
- `version` — голое `pos_integer()` (у версионируемой таблицы). `%Version{}` живёт на **входе**
  (`If-Match` → `Version.parse/1` → `get(id, version, context)`), а не в результате.
- View **MUST NOT** попадать в write-путь: `insert` / `update` / `save` принимают агрегат.
  Собирать агрегат из View запрещено — он не проходил доменной валидации и не знает инвариантов.
- Имя модуля View и его файл — `deps/core/docs/rules/app/13-repos.md`, «Раскладка».
- Генерируются `@enforce_keys`, `defstruct`, `@type t` (точный: `String.t()`, `DateTime.t()`,
  `Decimal.t()`, `pos_integer()`, `<Enum>.t()`), `@type write_t` (равен `t()`: ПДн-мест у View нет),
  именованные `@type` форм, `new/1` (keyword),
  маркер `__view__/0` и вложенный `<Aggregate>.View.Codec` — dump-only плагин (`loadable: false`),
  который регистрируется в реестре плагинов фасада. Презентер зовёт `OutCodec.dump(view)`
  (`deps/core/docs/rules/app/15-web-api.md`).
- `to_view/1` SHOULD собирать представление литералом `%View{...}` — неизвестный ключ там ловит
  компилятор. `new/1` — для динамической сборки; он отвергает ключ, не объявленный в `fields:`
  (`KeyError`, как и пропуск обязательного поля), иначе опечатка в имени необязательного поля
  ушла бы в API как `nil`.
- Поле `set:` / `map:` держит значение своего типа: `MapSet` и map с ключами вида, а не
  jsonb-форму. jsonb-колонка отдаёт множество списком, ключ и элемент enum, дату и `Decimal` —
  строкой: `new/1` приводит такое поле к форме типа (список — в `MapSet`, строку enum — в атом
  `cast/1`, значение Prim — `Core.Codec.coerce/2`; неприводимое остаётся как есть); литерал
  `%View{}` собирает `MapSet.new/1` и значения вида сам. Дамп тотален
  и не приведённую форму отдаёт тем же wire, но тип поля с ней расходится.
- По `__view__/0` компилятор отличает представление от любой другой struct: его требуют
  `view:` в `use Core.Repo`, в `use Repo.Pg.Schema` и вложенное `view:` самого `Core.View`.
- Enum-поля кодек не сериализует (атомы как есть) — как и в `<Aggregate>.Codec`.
- Дамп тотален по значению на всю глубину: поле формы читается по atom- **или** одноимённому
  строковому ключу (`Helper.Map.field/2`), непустой не-map на месте формы и не-список на месте
  `list:` проходят как есть. Источник формы — jsonb-колонка, а после round-trip через Postgres
  её ключи строковые; падать на этом read-путь не имеет права. Обязательность поля формы держит
  `@type`, не рантайм.
- Дополнительные конструкторы (`empty/2` и т.п.) пишутся руками после `use` и зовут `new/1`.

### jsonb-нагрузка на read-пути

Полиморфная нагрузка (снимки, состояния шагов) в домен на read-пути **не разбирается**, но и
«как записана» наружу не отдаётся: она лежит в форме внутреннего профиля, а уйти обязана во
внешнем. Перевод делает `Core.Codec.Redump` по спеке формы
(`{:prim, Mod} | {:map, %{ключ => спека}} | {:list, спека} | {:set, спека} |
{:dict, ключ, значение} | {:tagged, %{тег => спека}} | {:codec, Type}`, значение поля map — ещё и
`:sensitive`). `{:map, _}` — запись с полями, `{:dict, _, _}` — словарь (`nil` — часть без
перевода); `{:set, _}` пишет элементы в каноническом порядке wire — по JSON-кодировке элемента,
как плагин по полям.

- Спеку объявляет **тот кодек, который эту wire-форму пишет**, а не View: кто задал формат, тот его
  и описывает. Дублировать форму во View MUST NOT.
- Спеку типа из `fields:` / `variants:` и семейства с `variants:` выводит плагин
  (`11-domain.md`, «Плагин по полям (`fields:`)», «Варианты семейства (`variants:`)»); дублировать
  её руками MUST NOT: расхождение ручной спеки с кодеком ловит только сверочный тест.
- Ручной плагин объявляет спеку колбэком `redump_spec/1` — клаузой на ручной тип, ручной вариант
  (спека его полей) или семейство без `variants:`; функция `<форма>_redump_spec/0` — SHOULD NOT.
  Тип плагина без спеки — `ArgumentError` при первом пере-дампе, где названы тип и плагин.
- На спеку типа другого плагина ссылаются узлом `{:codec, Type}`, а не вызовом его функции: спеку
  разрешает фасад, переданный в `Redump.run/3`, при исполнении, и рекурсивный тип не разворачивается
  при сборке.
- `:sensitive` — значение поля `{:map, _}`: ключ удаляется из результата. Выведенная спека
  ставит его на sensitive-поле, ручная — там, где форма несёт секрет; `{:prim, Sensitive}` —
  `ArgumentError` у `validate!/1`.
- Спека полиморфной нагрузки собирается из деклараций её источников, а не выписывается списком:
  иначе новый вариант нагрузки молча останется в старом формате.
- Ссылка из View — `jsonb: Type`, если у формы есть тип плагина (тип по полям, вариант,
  семейство, ручной тип с колбэком). `jsonb: {Модуль, :функция}` остаётся для форм без типа —
  словаря, варианта, который выбирает родитель, тега вне jsonb; вызов идёт в рантайме,
  compile-зависимости View на кодек не появляется.
- jsonb без форматируемых Prim (`:uuid` / `:datetime` / `:date` / `:decimal`) на любой глубине —
  словарь строк, свободная map — MAY объявляться `type: :map`: переводить в ней нечего, значение
  уходит как есть, тип — `map()`, элементом `list:` — `[map()]`. Функция с пустой спекой
  `{:map, %{}}` ради такого поля — SHOULD NOT. Форма с форматируемым Prim — MUST `jsonb:`:
  `type: :map` отдал бы его во внутреннем профиле.

  ```elixir
  # плохо — функция существует только ради пустой спеки
  attrs: [jsonb: {<Aggregate>.Codec, :attrs_spec}]  # def attrs_spec, do: {:map, %{}}

  # хорошо
  attrs: [type: :map]
  ```

- `jsonb:` типизируется `map()`. Массив нагрузок объявляется `list: [jsonb: Type]` (или
  `list: [jsonb: {Мод, :спека}]`) — тогда точен и тип (`[map()]`), и пере-дамп идёт поэлементно;
  спека в этом случае описывает **элемент**, а не список.
- Redump тотален по значению (неизвестный тег, отсутствующий ключ, неприводимое значение —
  как есть) и строг по спеке: нераспознанная спека — ошибка программиста.
- Форма с ручной частью (колбэк `redump_spec/1`, `{Модуль, :функция}`) MUST быть закрыта
  контрактным тестом «read-wire == агрегатный wire» (`19-testing.md`), а не описана комментарием.

## Behaviour (`use Core.Repo`)

```elixir
use Core.Repo,
  only: :full | :read | :permanent | [atoms]
```

Генерирует `@callback` для выбранных методов.

| `only` | Методы |
|---|---|
| `:full` | `get get! list page find_many get_many insert update save delete exists? exists_all? count` |
| `:permanent` | как `:full`, без `delete` |
| `:read` | только чтение |
| list | явный список |

Тип элемента — `item` в таблице ниже — задаёт опция: `entity:` (агрегат) или `view:`
(представление).

| Метод | Возврат |
|---|---|
| `get` | `Result.t(item)` |
| `get!` | `item`; ошибка → `raise Exc` |
| `list` / `count` | `[item]` / `non_neg_integer()` |
| `page` | `Pagination.Result.t(item)` |
| `insert` / `update` / `save` | `Result.t(entity)` |
| `delete` | `Result.unit()` |
| `exists?` / `exists_all?` | `Result.t(boolean())` |

Опции типов (MUST для новых behaviour — иначе `item` вырождается в `struct()`, а id в `term()`):

| Опция | Значение | Где |
|---|---|---|
| `entity:` | модуль агрегата | write-репо |
| `view:` | модуль представления | read-репо |
| `id:` | Prim идентификатора | обе |

`entity:` и `view:` взаимоисключающие, `view:` вместе с `insert` / `update` / `save` / `delete`
— `CompileError`: инвариант «write — агрегат, read — View» проверяет компилятор, а не ревью.

Version-аргумент: `%Version{} | :current`.

## Generic `use Core.Repo.Pg`

Для агрегатов **без событий**, read-репо и репозиториев актора. State-stored агрегат с событиями —
`Repo.Pg.StateStored` (см. ниже), он же пробрасывает все перечисленные опции внутрь. `schema:`
называет каноническую `<Aggregate>.Schema` / `<ReadModel>.Schema`, общую с read-путём при
совпадении формы строки; `Specs` — корневые `<Aggregate>.Specs` / `<ReadModel>.Specs`, общие для
write и read.

```elixir
use Repo.Pg,
  behaviour: Project.Domain.<BC>.<Aggregate>.Repo,
  schema: <Aggregate>.Schema,
  to_entity: &<Aggregate>.Schema.to_entity!/1,
  to_model: &<Aggregate>.Schema.to_model!/1,
  to_id: &<Aggregate>.Schema.dump_id/1,
  query: <Aggregate>.Specs.base_query(),
  default_filters: &<Aggregate>.Specs.default/1,
  shadow_copy?: true,
  id: Agg.ID,
  entity: Agg,
  errors: Agg.Errors,
  constraint_errors: [
    unique: [name: :already_exists]
  ]
```

`errors:` — модуль через родителя агрегата (`<Aggregate>.Errors`), не leaf-alias `Errors`.
Репозиторий актора `*.Repo.Pg` MUST NOT дублировать тексты ошибок.

Макрос кладёт в модуль атрибут `@pg` — `%Core.Repo.Pg.Config{}`, единственную форму конфигурации
для обоих write-builder'ов и кастомных методов (`Repo.Pg.get_by(@pg, …)`,
`Repo.Pg.page_by(@pg, …)`). Правка ключа — `%{@pg | …}`.

Запись переопределяется через `persist/2,3`: `save/2,3` делегирует в него, а `persist` по
умолчанию решает «insert или update» и зовёт **модульные** `insert`/`update`. Модуль,
переопределивший `insert`/`update`, получает свой `save` без ручного переопределения. Поэтому
`save` в `only:` требует `insert` и `update` в том же наборе — иначе `CompileError` про `only:`.
`Repo.Pg.save/4` вне макроса сохраняет прежнюю семантику: выбирает между generic `insert/4` и
`update/4`, потому что модуля реализации у вызывающего нет.

`constraint_errors:` — опционально; keyword `[constraint_type: [field: error_code]]`. Типы: `unique`
/ `foreign_key` / `check` / `exclusion`. Коды проверяются compile-time через `errors.domain/3`.

Поле MUST соответствовать `*_constraint` в `changeset/2`: сверка идёт с `error_type` ошибки
changeset, а не с типом ограничения (`foreign_key_constraint/3` пишет `:foreign`) — перевод
делает макрос. Незаявленный в `changeset/2` маппинг молча не сработает, поэтому соответствие
деклараций — и у агрегата, и у `children:` — проверяется тестом (`19-testing.md`,
«`constraint_errors`»).

Составной unique-индекс Ecto регистрирует на **первое** поле списка `unique_constraint/3` (если
не задан `error_key:`), а сверка идёт по полю ошибки changeset: маппинг на остальные поля мёртв и
MUST NOT объявляться.

```elixir
# changeset/2: unique_constraint(changeset, [:owner_id, :name])

# плохо — ошибка changeset лежит на :owner_id, маппинг по :name не сработает никогда
constraint_errors: [unique: [name: :already_exists]]

# хорошо
constraint_errors: [unique: [owner_id: :already_exists]]
```

Read-репозиторий — тот же макрос, другой декодер строки:

```elixir
use Repo.Pg,
  behaviour: Project.Domain.<BC>.<Aggregate>.ReadRepo,
  schema: <ReadModel>.Schema,
  to_view: &__MODULE__.to_view/1,
  to_id: &__MODULE__.dump_id/1,
  query: <ReadModel>.Specs.base_query(),
  default_filters: &<ReadModel>.Specs.default/1,
  id: Agg.ID,
  errors: Agg.Errors
```

| Опция | write-репо | read-репо |
|---|---|---|
| `to_entity:` | обязателен | — (запрещён вместе с `to_view:`) |
| `to_view:` | `CompileError` | обязателен |
| `to_model:` | обязателен | не нужен |
| `shadow_copy?:` | `true` при load → mutate → save | `false` (дефолт) |
| `entity:` | guard `insert` / `update` / `save` | — |

Guard по типу результата у read-методов не заводится: представление никогда не приходит
аргументом — на вход идут id, пагинация и `%Context{}`.

Read-репозиторий над таблицей (исключение — read-модель без таблицы,
`deps/core/docs/rules/app/13-repos.md`, «Read-модель») читает её через каноническую Ecto-схему
таблицы: `<ReadModel>.Schema` (у state-stored агрегата с чтением своей таблицы —
`<Aggregate>.Schema`). При совпадении таблицы, набора колонок, типов/`Ecto.Enum`-значений и
маппинга write `Repo.Pg` и `ReadRepo` MUST использовать эту одну схему; отдельная идентичная
`Repo.Pg.Schema` MUST NOT. Узкая `<ReadModel>.ReadRepo.Pg.Schema` заводится при поднаборе
колонок, другой форме строки/маппинге или независимости от полной read-модели. Read-путь не
валидирует строку через Prim и `to_view/1` держит у себя — в `.Pg`; расхождение формы строки с
миграцией всплывает на тесте `to_view/1`.

Семантики:

- Чтение → domain через bang `to_entity` (опция `use Repo.Pg` — bang-mapper); при
  `shadow_copy?: true` — `Repo.Sc.put`.
- Чтение read-репо → View через тотальный `to_view` (`Repo.Sc` не участвует).
- Эталон Sc ключуется парой `{модуль сущности, id}` (`Repo.Sc.find(context, Entity, id)`): разные
  агрегаты могут делить идентификатор (агрегат, чей id — id другого агрегата).
- `Repo.Sc.init/1` / `clear/1` / `delete/1` возвращают контекст, и дальше работать нужно с
  возвращённым: контекст неизменяем, а старая копия держит уже удалённую ETS-таблицу (`put` / `find`
  по ней — no-op).
- Таблица `Repo.Sc` принадлежит процессу, вызвавшему `init/1`: приватная ETS доступна только
  владельцу. В чужом процессе (контекст уехал в `Task`, подписчик передал его процессу агрегата)
  `put` — no-op, `find` — `nil`, `delete` / `clear` чужую живую таблицу не трогают: ключ снимают
  только для своей или мёртвой. Это то же поведение, что при выключенном кэше, и на корректность
  записи оно не влияет — без эталона `Children.sync` идёт широким diff.
- `not_found` / `version_mismatch` / `incomplete_result` / `no_ids` →
  `errors.domain(behaviour, code, detail)`.
- `insert`/`update`/`save`: замапленный DB-constraint → `{:error, Error.t()}` через
  `errors.domain(behaviour, code, detail)`; незамапленный (и любой провал `changeset/2`) →
  `%Error{kind: :app, ns: :repo, code: :write_failed}`, который строит сам `Repo.Pg`:
  в `detail` — `%{schema:, errors: %{поле => [текст]}}` (`Repo.Pg.changeset_errors/1`).
  `Ecto.Changeset` наружу не выходит — контракт репозитория не знает про Ecto.
- `delete` — hard `delete_all` по scope; soft-delete — через update entity.
- Scope: `read_scope` = query + `default_filters`; `write_scope` = без order/preload/select.
- `insert`/`update`/`save` возвращают **входной** агрегат, а не декодированную строку: сразу
  после записи у строки не прогружены `has_many`, и её decode потерял бы детей. Он же уходит
  эталоном в `Repo.Sc` — регистрацией после commit (`Core.DAO.AfterCommit.register/1`).
- Возврат — состояние, от которого мутируют дальше. Call site связывает его, если после записи
  продолжает работу с агрегатом (`save` → mutate → `save`); игнорирует, если на записи
  заканчивает — обычный случай по «Load/save агрегата — в одной функции» (`20-agreements.md`).
  Продолжать от **входного** значения MUST NOT: у агрегата с событиями они там не вычищены, и
  второй flush упрётся в занятую версию потока хранилища событий (`:version_mismatch`).

## Schema (`<aggregate>/schema.ex`, `<read_model>/schema.ex`)

Одна таблица и одна форма строки — одна каноническая `Schema` в корне владельца таблицы:
у state-stored агрегата — `<Aggregate>.Schema` (`<aggregate>/schema.ex`), у отдельной read-модели
— `<ReadModel>.Schema` (`<read_model>/schema.ex`). При совпадении таблицы, набора колонок,
типов/`Ecto.Enum`-значений и маппинга её используют и write `Repo.Pg`, и `ReadRepo`; вторая
идентичная Ecto-схема, в том числе `Repo.Pg.Schema`, MUST NOT. Узкая read-only
`<ReadModel>.ReadRepo.Pg.Schema` — исключение для реально другой read-формы
(`deps/core/docs/rules/app/13-repos.md`, «Read-модель»). Read-модель event-sourced агрегата или
проекции без state-stored write-репозитория может оставаться обычным Ecto-schema (`use
Ecto.Schema`, без write-API); write-API в неё не добавляется.

Обязательные конвенции:

- `@primary_key {:id, :binary_id, autogenerate: false}`
- `@foreign_key_type :binary_id`
- Явные `field :created_at/:updated_at/:deleted_at, :utc_datetime` — **не** `timestamps()`
- Optimistic lock: integer `version`

У канонической схемы state-stored агрегата (только у неё есть write-API):

- Аудит FK: `created_by_id` / `updated_by_id` / `deleted_by_id` → `belongs_to` UserSchema
- Дочерние сущности — **отдельные таблицы** + `has_many`, **не** `embeds_*`

Дочерняя state-stored сущность следует тому же правилу: одна каноническая
`<Aggregate>.<Child>.Schema` используется и `children:`, и чтением.

Таблицы read-модели проекций им не подчиняются — jsonb на read-пути легален
(`deps/core/docs/rules/app/13-repos.md`, «Проекции read-модели»).

Обязательный API канонической схемы state-stored агрегата:

| Функция | Направление | Возврат | Кто пишет |
|---|---|---|---|
| `to_entity/1` | DB row → domain | `Result.t(entity)` | руками |
| `to_entity!/1` | DB row → domain | `entity`; ошибка → `raise Exc` | `use Repo.Pg.Schema` |
| `to_model/1` (у дочерних схем — `to_models/1`) | domain → map | `Result.t(map())` | руками |
| `to_model!/1` | domain → map | `map()`; ошибка → `raise Exc` | `use Repo.Pg.Schema` |
| `dump_id/1` | domain ID → binary_id string | `InCodec.dump(id)` | `use Repo.Pg.Schema` |
| `changeset/2` | schema + attrs | `Ecto.Changeset.t()` | руками |

Bang-обёртки и `@type t` не пишутся руками — их даёт `Core.Repo.Pg.Schema`, поставленный **после**
блока `schema/2` (нужен `defstruct`):

```elixir
schema "<entities>" do
  # ...
end

use Repo.Pg.Schema,
  entity: Agg,
  id: Agg.ID
```

`id:` — отдельная опция, не обязательно `<entity>.ID`: у агрегата, чей id — id другого
агрегата, это Prim того агрегата (`<Other>.ID`).

Каноническая схема read-модели без state-stored write-репозитория — обычный Ecto-schema
(`use Ecto.Schema`) формы строки: таблица, колонки, типы/`Ecto.Enum`-значения и маппинг; режим
`view:` её не оборачивает, `@type t` объявляется руками. `to_view/1` каждого `ReadRepo` остаётся
у него — в его `.Pg` — и передаётся в `use Core.Repo.Pg` опцией `to_view:` вместе с `to_id:`
(захват `dump_id/1` из `.Pg` или сгенерированного на схеме). Узкая read-only
`<ReadModel>.ReadRepo.Pg.Schema` MAY объявлять `to_view/1` в себе и использовать
`use Core.Repo.Pg.Schema, view:` (`entity:` и `view:` взаимоисключающие):

```elixir
schema "<entities>" do
  # ...
end

use Repo.Pg.Schema,
  view: <Aggregate>.View,
  id: Agg.ID
```

| Функция | Направление | Возврат | Кто пишет |
|---|---|---|---|
| `to_view/1` | DB row → View | `View.t()` | руками |
| `dump_id/1` | domain ID → binary_id string | `InCodec.dump(id)` | `use Repo.Pg.Schema` |

`to_view/1` **тотален**: значения строки переносятся во View как есть — без `InCodec.load`,
без `Prim.new`, без ручной сборки Prim. Валидации на read-пути нет, значит нет и `{:error, _}`,
который разворачивала бы bang-обёртка. Отсутствие `to_view/1` — `CompileError` (проверка после
компиляции схемы). `changeset/2` в узкой read-схеме не объявляется: писать через неё нечего.
Схема другой read-модели/контекста как своя MUST NOT, исключение — вложенная read-only схема
своего контекста (`deps/core/docs/rules/app/13-repos.md`, «Read-модель»).

Safe — источник истины: при наличии entity-codec (`<Aggregate>.Codec` / `Outbox.Codec`) — **MUST**
`InCodec.load(Entity, attrs)` / `InCodec.dump(entity)`; Schema только remap колонок ↔ wire-ключи (+
DB-only FK / JSON string-keys). Без `Prim.new` / ручной сборки struct. Bang —
`Result.unwrap!(to_entity/to_model(...))` (`%Error{}` → `Exc`).

Дамп фасада читается по строковым wire-ключам (`11-domain.md`, «Codec (Prim и Entity)»): колонка —
атом схемы, значение — `dumped["<wire-ключ>"]`. Доступ `dumped.id` к дампу плагина по полям —
`KeyError` при исполнении.

```elixir
# плохо — атомарный ключ: дамп плагина по полям его не содержит
%{id: dumped.id, topic: dumped.topic}

# хорошо — lib/core/outbox/repo/pg/schema.ex
def to_model(%Record{} = record) do
  dumped = Config.codec().dump(record)

  {:ok, %{id: dumped["id"], topic: dumped["topic"], errors: dumped["errors"]}}
end
```

Когда какой вызов:

- Свои строки / persist валидного domain (`use Repo.Pg`, write-путь агрегата, …) → bang
  (`to_entity!` / `to_model!`).
- Dirty/infra (например Outbox `reserve_rows`) → safe (`to_entity` / `to_model`).

Опции `use Repo.Pg` `to_entity:` / `to_model:` — **bang-функции** (возврат entity/map):
`&Schema.to_entity!/1`, `&Schema.to_model!/1`.

В `to_entity`/`to_model` — `alias Project.Codec.Internal, as: InCodec` → полный
`InCodec.load(Entity, map)` / `InCodec.dump(entity)` через entity-codec; Schema remaps root-поля под
колонки БД (`created_by_id` ↔ `created_by`, …).

Changeset: `@required` / `@optional` через `~w(...)a` → `cast` → `validate_required` →
`foreign_key_constraint` (и `unique_constraint` при необходимости).

В `to_entity` поле `events: []` — события лежат в хранилище событий, не в строке агрегата; у
агрегата с `use Core.Struct, events:` ключ `events` можно не указывать — пустая коллекция по
умолчанию.

## Specs

Именованные `Ecto.Query.dynamic_expr()` + `base_query/0`.

Общие `base_query`, предикаты, фильтры и ACL живут у владельца схемы/таблицы (`<Aggregate>.Specs`
у state-stored агрегата, `<ReadModel>.Specs` у отдельной read-модели) и используются write- и
read-репозиториями, композируются `dynamic(^a() and ^b())`. `Repo.Pg.Specs` допустимы только при
реальном write-отличии запроса; локальные `Specs` `ReadRepo` содержат только его уникальные
фильтры, сортировки, `select` или `Specs` узкой схемы. Одинаковый предикат, `base_query` и
`default/1` ACL MUST NOT копироваться (`deps/core/docs/rules/app/13-repos.md`, «Specs»). Общие
схема и `Specs` — статические модули, не фасад и не вызов другого `ReadRepo`; зависимость write на
статический `<Aggregate>.Specs` не является зависимостью на `ReadRepo`.

Value-фильтр MUST принимать доменное значение поля и дампить его сам: `Prim` (включая
`Prim.Compose`) → `InCodec.dump/1`, `Enum` → `<Enum>.dump/1`, поле `type:` — значение как есть,
коллекции вида `list` / `set` / `map` — поэлементно тем же способом (у `map` — ключи и значения).
Wire-значение в `Specs` MUST NOT передаваться: вызывающий с wire-значением строит `Prim` на своей
границе; тесты передают доменные значения. Общий helper дампа в `Core` MUST NOT заводиться;
приватный helper в `Specs` MAY повторять вызов дампа поля. Дамп — в публичном фрагменте;
композитные фрагменты передают доменное значение дочерним.

Равенство по необязательному полю MUST принимать доменное значение или `nil`: `nil` MUST
строить `is_nil/1`, не `== ^nil`, и MUST NOT значить «нет фильтра». У обязательного поля `nil`
MUST давать `FunctionClauseError`. Предикаты кроме равенства MUST NOT принимать `nil`.
«Нет фильтра» — фрагмент не добавляется; вызывающий MUST отличать его от `nil`-значения отдельным
признаком.

```elixir
# общие фрагменты — в корневых <Aggregate>.Specs / <ReadModel>.Specs; вложенные дополняют уникальным

def not_deleted(_context), do: dynamic([e], is_nil(e.deleted_at))

def only_own(%Context{} = context) do
  user_id = User.Current.get!(context) |> InCodec.dump()
  dynamic([e], e.created_by_id == ^user_id)
end

def by_name(%Name{} = name), do: dynamic([e], e.name == ^InCodec.dump(name))

def by_closed_at(nil), do: dynamic([e], is_nil(e.closed_at))
def by_closed_at(%ClosedAt{} = at), do: dynamic([e], e.closed_at == ^InCodec.dump(at))

def base_query do
  from(e in Schema, preload: [:children], order_by: [asc: e.created_at])
end
```

Композиция: `dynamic(^a() and ^b())`. Подключаются через `default_filters:` в `use Repo.Pg`.

## Savepoint (`Core.DAO.Savepoint`)

Функция одного шага внутри уже открытой транзакции MAY нести аннотацию `@savepoint` вместо
ручного `Core.DAO.Savepoint.run/2`: тело `def`/`defp` исполняется в SAVEPOINT, и откат шага не
роняет транзакцию соседних. `use Core.DAO.Savepoint` ставит движок `Core.DefAnnotation`
(ADR-0102); runtime один — `run/2`, и владелец аннотации — тот же модуль (ADR-0120). Ручной
вызов остаётся равноправным.

```elixir
defmodule Project.Domain.<BC>.ImportRows do
  use Core.DAO.Savepoint

  @savepoint []
  defp import_row(row, %Context{} = context) do
    with {:ok, record} <- parse(row),
         do: @repo.insert(record, context)
  end
end

# плохо — `@savepoint` и `@transact` на одной функции: savepoint в начале транзакции не
# отделяет шаг, а при обратном порядке `use` вызов упирается в `ArgumentError`
@transact []
@savepoint []
def import_row(row, context), do: @repo.insert(row, context)

# хорошо — шаг внутри транзакции пачки
@savepoint []
def import_row(row, context), do: @repo.insert(row, context)
```

- Значение — литеральный keyword: `@savepoint []` (дефолт: `dao` — `Core.Config.dao/0` в
  рантайме вызова) или `@savepoint dao: Project.Infra.DAO`. Голый `@savepoint` аннотацией не
  является. Не-keyword, неизвестный ключ, повтор ключа, `dao: nil` и неатомный `dao:` —
  `CompileError`; опции у `use` — `CompileError`. Опции относятся к функции (имя и арность), не
  к клаузе.
- Виды — `def` и `defp`; `@doc` у `defp` не требуется. Порядок `use`: `Core.Options` →
  `Core.Otel.Span` → `Core.DAO.Savepoint` — опции проверяются до savepoint'а, span один на шаг.
- Семантика наследуется от `run/2`: результат тела (`:ok`, `{:ok, _}`, `{:error, _}`) не
  меняется; `{:error, _}` и исключение откатывают только шаг, успех — RELEASE. Вне открытой
  транзакции `dao` — `ArgumentError`.
- Аннотируется шаг, не usecase: savepoint в начале транзакции ничего не даёт. На одной функции
  с `@transact` — MUST NOT.
- Вложенный `repo.transact` savepoint'ом не является: Ecto не ставит SAVEPOINT, и откат
  внутреннего блока помечает на откат всю транзакцию.
- Пропуск шага MUST быть виден вызывающему: аннотация счётчик не ведёт
  (`deps/core/docs/rules/app/12-errors.md`, «Ошибка строки в пакетной обработке»).

Проверяется: `test/core/dao/savepoint_test.exs` — `ArgumentError` вне транзакции, RELEASE и
откат шага, `dao:`, `defp`, клаузы и отказы сборки.

## Write state-stored агрегата (`use Core.Repo.Pg.StateStored`)

State-stored агрегат с событиями и outbox (с дочерними таблицами или без) MUST использовать
`Repo.Pg.StateStored` — надстройку над `Repo.Pg`. Руками `insert`/`update`/`save` не писать.

```elixir
use Repo.Pg.StateStored,
  behaviour: Project.Domain.<BC>.<Aggregate>.Repo,
  schema: <Aggregate>.Schema,
  to_entity: &<Aggregate>.Schema.to_entity!/1,
  to_model: &<Aggregate>.Schema.to_model!/1,
  to_id: &<Aggregate>.Schema.dump_id/1,
  query: <Aggregate>.Specs.base_query(),
  default_filters: &<Aggregate>.Specs.default/1,
  shadow_copy?: true,
  id: Agg.ID,
  entity: Agg,
  errors: Agg.Errors,
  constraint_errors: [unique: [name: :already_exists]],
  event_codec: Agg.Event.Codec,
  outbox: Agg.Outbox,
  children: [
    [
      schema: <Aggregate>.<Child>.Schema,
      fk: :agg_id,
      constraint_errors: [agg_children_other_id_fkey: :unknown_other]
    ]
  ]
```

Свои опции (сверх опций `Repo.Pg`):

| Опция | Обяз. | Значение |
|---|---|---|
| `event_codec:` | да | `<Aggregate>.Event.Codec`; его `type:` — тип агрегата в потоке хранилища событий |
| `outbox:` | да | `<Aggregate>.Outbox` (`family:` сверяется с семейством кодека) либо `:none` |
| `children:` | нет | `[[schema:, fk:, key:, constraint_errors:], …]`; строки — из `<Aggregate>.<Child>.Schema.to_models/1`, схема та же, что у чтения дочерней таблицы |
| `entity:` | да | в `Repo.Pg` опциональна, здесь обязательна (по ней строятся заголовки) |
| `id:` | да | в `Repo.Pg` опциональна, здесь обязательна: сверяется на компиляции с Prim агрегата кодека |

Поле событий агрегата `entity:` — `entity.events`: у структуры по полям его объявляет
`use Core.Struct, events:` с семейством кодека `event_codec:`, сверку проводит сборка
репозитория (`11-domain.md`, «State-stored»); ручной `defstruct` объявляет `events` сам.

`outbox: :none` — агрегат не публикует события наружу: они пишутся в хранилище, записей outbox
нет, семейство сверять не с чем. Опция остаётся обязательной у обоих write-builder'ов: отказ от
публикации MUST объявляться явно, пропуск ключа — `CompileError`. Опциональный ключ выключал бы
публикацию молча — забытая опция видна только в проде, по неуехавшим событиям.

Проверяется: `CompileError` «нет обязательных опций: [:outbox]» и записи outbox при `:none` —
`test/core/repo/pg/state_stored_test.exs`, `test/core/es/aggregate/repo/pg_test.exs`.

Что макрос генерирует (одна транзакция на запись):

0. `written` — входной агрегат с очищенными `events`
1. `Repo.Pg.insert`/`update` — строка агрегата (эталоном в `Repo.Sc` уходит `written`)
2. дочерние строки через `Repo.Pg.Children` — точечно, а не перезаписью коллекции
3. flush: операция событий `Core.Es.Operation.stamp` → `<Aggregate>.Outbox.from_events` →
   `Core.Es.Store.append` → шифрование ПДн-значений записей outbox → `Outbox.Repo.append`
   (`23-personal-data.md`, «Форма в хранении и доставке»)
4. возврат `written`

Очистка событий идёт **до** записи, а не после: эталоном `Repo.Pg.insert/4` кладёт то, что ему
передали, и очистка после записи разошлась бы с эталоном. В шаги 1 и 2 идёт `written`, в шаг 3 —
исходный агрегат: события нужны там непустыми.

`update` перед шагом 0 сверяет агрегат с эталоном `Repo.Sc`: состояние изменено, а событий нет —
`ArgumentError`. Версию проверяет только `append` хранилища событий (`optimistic_lock` на строке
агрегата нет), и мутация без события обошла бы эту проверку молча.

Непрерывность потока при записи не проверяется: поток state-stored агрегата MAY начинаться не с 1
(агрегат создан без события) и иметь разрывы — мутация без события, но только без эталона
(`shadow_copy?: false` или агрегат в этом контексте не читался). Отказ `append` —
`errors.domain(behaviour, :version_mismatch, %{aggregate_id, expected, actual, source: :storage})`,
транзакция откатывается целиком («Хранилище событий»). Сверка версии строки у `get` / `update` —
тот же код с detail `%{id, expected, actual, source: :expected}`: повтора она не даёт.

Стратегия записи детей (`Core.Repo.Pg.Children`):

| Путь | Запросов на дочернюю таблицу |
|---|---|
| `insert/3` — родитель только что создан | `insert_all` (без `on_conflict`) |
| `update/3` с эталоном (`Repo.Sc`) | 0..2: `delete_all` исчезнувших ключей + upsert новых и изменившихся |
| `update/3` без эталона (`shadow_copy?: false` / агрегат не читался) | 2: `delete_all` всего, чего нет в наборе, + upsert набора |

Diff считается по обеим сторонам от одной и той же `to_models/1` (эталон-агрегат vs текущий), не по
строке из БД: jsonb после round-trip через Postgres получает строковые ключи, и diff был бы вечным.

Опции внутри `children:`:

| Опция | Обяз. | Значение |
|---|---|---|
| `schema:` | да | Ecto-схема с `to_models/1` |
| `fk:` | да | колонка внешнего ключа на агрегат (проверяется по схеме) |
| `key:` | нет | колонки, уникальные внутри агрегата; default — составной PK схемы без `fk` |
| `constraint_errors:` | нет | `[<имя constraint'а в БД>: <код>]`; у детей нет `changeset/2`, маппинг — по имени constraint'а. Коды проверяются compile-time по `errors:`, имена — тестом. FK на сам агрегат (колонка `fk:`) не мапится: строка родителя пишется той же транзакцией раньше |

Требования к дочерней схеме:

- `to_models/1` возвращает **все** колонки таблицы — пропущенную обнулит
  `on_conflict: {:replace, …}`;
- ключ уникален внутри набора: дубль — `ArgumentError` (при upsert он был бы тихим затиранием);
- `query:` агрегата прогружает дочерние ассоциации целиком и без фильтров — эталон в `Repo.Sc`
  это прочитанный агрегат, и неполный эталон даст diff с пропущенными удалениями.

`save/3` делегирует в `persist/3` — точку переопределения записи. По умолчанию `persist` решает
«insert или update» и зовёт модульные `insert`/`update`, поэтому переопределённые в модуле
`insert`/`update` пишут строку, детей, события и outbox и через `save`. Свою копию решения
«строка уже есть» builder не держит: `StateStored` переопределяет только `persist`, оборачивая
выбор транзакцией.

По `event_codec:` макрос генерирует и страницу потока агрегата `page_stream/4` («Страница потока»):
колбэка в `use Core.Repo` у неё нет, usecase зовёт её у реализации из `Core.Config.repo!/1`.

## Write event-sourced агрегата (`use Core.Es.Aggregate.Repo.Pg`)

Event-sourced агрегат (`11-domain.md`, «Event-sourced») хранится только событиями: строки
состояния нет, и репозиторий строится не на `Repo.Pg`. Behaviour — `use Core.Es.Aggregate.Repo`,
реализация — `use Core.Es.Aggregate.Repo.Pg`; `insert` / `update` / `save` у агрегата нет.

```elixir
defmodule Project.Domain.<BC>.Account.Repo do
  use Core.Es.Aggregate.Repo,
    aggregate: Project.Domain.<BC>.Account
end

defmodule Project.Domain.<BC>.Account.Repo.Pg do
  alias Project.Domain.<BC>.Account

  use Core.Es.Aggregate.Repo.Pg,
    behaviour: Project.Domain.<BC>.Account.Repo,
    errors: Account.Errors,
    outbox: Account.Outbox
end
```

Связь называет один владелец (ADR-0084): behaviour — агрегат, реализация — behaviour. Prim
идентификатора behaviour берёт у кодека событий агрегата (`aggregate_id:` его семейства), а
реализация агрегат и Prim — у behaviour (`__es_aggregate_repo__/0`); `id:` у behaviour и
`aggregate:` / `id:` у реализации — неизвестные опции.

Кодек событий берётся из `event_codec:` агрегата, отдельной опции нет; `repo:` и `codec:` —
опциональны, по умолчанию `Core.Config`; `snapshot:` — «Снапшоты» ниже; `outbox: :none` — как у
state-stored («Write state-stored агрегата»). Реализация резолвится по конвенции `<Behaviour>.Pg`
(«DI»). `repo:` — репозиторий чтения состояния, транзакции команды и записи событий; `codec:` —
фасад чтения и адреса агрегата в трейсе. Оба — из конфигурации реализации
(`__es_read_cfg__/0`), её же берёт процесс агрегата (ADR-0095).

Проверяется: `CompileError` в `use Core.Es.Aggregate.Repo` — `aggregate:` не event-sourced
агрегат; в `use Core.Es.Aggregate.Repo.Pg` — `behaviour:` не `use Core.Es.Aggregate.Repo`,
семейство кодека называет владельцем потока не агрегат behaviour, нет `outbox:`, в `errors:` нет
clause `:version_mismatch`, событие `outbox:` не из семейства кодека.

| Функция | Возврат | Исходы |
|---|---|---|
| `get(id, version, context)` | `Result.t(state)` | пустой поток при `:current` — `%Agg{id: id, version: nil}`; `%Version{}` мимо головы потока — `:version_mismatch`, у пустого `actual: nil` |
| `get_decision(id, version, context, fun)` | `Result.t(decision, reason \| Error.t())` | версия сошлась или `:current` — `fun.(state)`, у пустого потока при `:current` — от незаведённого агрегата; пустой поток при `%Version{}` — `fun.(незаведённый)`: `{:error, _}` как есть, `{:ok, _}` — `:version_mismatch` с `actual: nil`; непустой поток мимо версии — `:version_mismatch`, `fun` не вызывается |
| `get_many(pairs, context)` | `Result.t([state])` | один запрос, состояния в порядке пар; все расхождения — одна `:version_mismatch`; повтор id — `ArgumentError` |
| `append(events, context)` | `Result.unit()` | `[]` — без запросов; пачка потоков одного типа атомарна; ключ, занятый другим агрегатом, — `code:` модуля ключа («Резервы ключей»); событие не из `tags:` кодека — `FunctionClauseError` |
| `refresh(state, version, context)` | `Result.t(state)` | хвост потока после `state.version` → `fold/2` → сверка `version` |
| `page_stream(id, limit, offset, context)` | `Result.t(Pagination.Result.t(Es.Event))` | «Страница потока» |

- `get` / `get_decision` / `get_many` / `refresh` / `page_stream` — читающие, `append` —
  изменяющая: изменяющий usecase держит `get_decision` (`get`) → `Agg.execute/2` → `append` в
  теле одной функции под одним `Transact.run` (`20-agreements.md`, «Load/save агрегата — в одной
  функции»).
- `:not_found` репозиторий не отдаёт: существование агрегата решает `decide` по `version: nil`,
  и при явной `%Version{}` на пустом потоке тоже — `get_decision` прогоняет решение на
  незаведённом агрегате (ADR-0016).
- Команда с явной `%Version{}` SHOULD идти через `get_decision` или `Agg.Process.execute`: `get`
  отказывает на пустом потоке `:version_mismatch` до решения домена (ADR-0016).
- Свёртка `:version_mismatch` с `actual: nil` в незаведённый агрегат в коде потребителя MUST NOT:
  на создающей команде она молча пропускает `If-Match` (ADR-0016).
- `fun` у `get_decision` MUST NOT писать: функция читающая, а решение, принятое на пустом потоке
  при `%Version{}`, отбрасывается уже после чтений `fun` (ADR-0016).
- `get_many` — исключение: явную версию сверяет до решения, пустой поток при `%Version{}` —
  `:version_mismatch`; команда на несколько агрегатов не даёт отдельного решения на каждый
  (ADR-0016).
- Следующая команда той же функции MAY идти от состояния из `Agg.execute/2` без повторного `get`:
  оно уже учитывает записываемые события. Несколько команд одного агрегата одним решением —
  цепочка `&Agg.execute(&1, commands)` в `get_decision` (`11-domain.md`, «Event-sourced»).
- `append` сам открывает `Transact.run(dao)`: `Core.Es.Operation.stamp` →
  `<Aggregate>.Outbox.from_events` → `Core.Es.Store.append` с непрерывностью потока → резервы
  ключей («Резервы ключей») → шифрование ПДн-значений записей outbox → `Outbox.Repo.append`.
  Отказ записи событий — `errors.domain(behaviour, :version_mismatch, detail)` с detail
  `%{aggregate_id, expected, actual, source: :storage}`; у `get` / `get_decision` / `refresh`
  detail той же формы с `source: :expected`, у `get_many` — их список в порядке пар. Реакцию
  задаёт `source:`: отказ хранилища MUST повторяться («Транзакция команды (`Core.Es.Transact`)»),
  сверка ожидаемой версии — MUST NOT.
- Нечитаемый поток (неизвестный тег, разрыв версий, чужой `aggregate_id`) у `get` /
  `get_decision` / `get_many` / `refresh` — исключение, а не `{:error, _}`; `page_stream` отдаёт
  ошибку загрузки `{:error, _}` на всю страницу («Страница потока»).
- Форму результата вызывающему знает компилятор: головы — `%Agg.ID{}` / `%Agg{}`, `get` /
  `refresh` сужены до `{:ok, %Agg{}}`, `get_decision` — до `{:ok, _} | {:error, _}`, `get_many` —
  до `{:ok, list}`, `append` — до `:ok`, `page_stream` — до `{:ok, %Pagination.Result{}}`. Чужой
  ID, опечатка в поле прочитанного состояния или страницы и невозможная clause — предупреждение
  при сборке; элементы списков `get_many`, `append` и страницы, состояние в `fun` и решение
  `get_decision` компилятор не сверяет. Переопределение функции
  (`defoverridable`) MUST сохранять закрытую голову и сужение (`20-agreements.md`, «Генерируемые
  функции»).

Репозиторий event-sourced агрегата MUST быть один — в каталоге агрегата (`<aggregate>/repo*`),
без `default_filters`, репозиториев записи актора и `Repo.Sc`; доступ решают usecase (роли из
`Context`) и `decide` (владение по состоянию и `by` команды). Удаление агрегата — доменное
событие, `delete` нет.

```elixir
# плохо — репозиторий актора фильтрует восстановленное состояние: доступ ушёл из usecase и decide
defmodule Project.Domain.<BC>.Account.<Actor>.Repo.Pg do
  alias Project.Domain.<BC>.Account

  def get(id, version, context, opts \\ []) do
    with {:ok, account} <- Account.Repo.Pg.get(id, version, context, opts),
         :ok <- only_own(account, context),
         do: {:ok, account}
  end
end

# хорошо — один репозиторий агрегата; роль проверяет usecase, владение — decide по by команды
Core.Es.Transact.run(fn ->
  with {:ok, {events, _account}} <-
         @repo.get_decision(id, version, context, &Account.execute(&1, command)),
       do: @repo.append(events, context)
end)
```

```elixir
# плохо — свёртка отказа предусловия: создающая команда с If-Match проходит на пустом потоке
with {:ok, account} <- blank(@repo.get(id, version, context), id),
     {:ok, {events, _account}} <- Account.execute(account, command),
     do: @repo.append(events, context)

defp blank({:error, %Error{code: :version_mismatch, detail: %{actual: nil}}}, id),
  do: {:ok, %Account{id: id}}

# плохо — запись в fun: решение, отброшенное :version_mismatch, уже оставило свою запись
@repo.get_decision(id, version, context, fn account ->
  with {:ok, {events, _account}} <- Account.execute(account, command),
       :ok <- @repo.append(events, context),
       do: {:ok, events}
end)

# хорошо — решение на незаведённом агрегате: отказ — ошибка decide, принятие — :version_mismatch
Core.Es.Transact.run(fn ->
  with {:ok, {events, _account}} <-
         @repo.get_decision(id, version, context, &Account.execute(&1, command)),
       do: @repo.append(events, context)
end)
```

### Снапшоты

Длинный поток MAY читаться от снапшота: `snapshot: [every: N, version: V]` в
`use Core.Es.Aggregate.Repo.Pg`. `every:` обязателен и без значения по умолчанию, `version:` —
целое, по умолчанию 1; без опции снапшоты выключены.

```elixir
use Core.Es.Aggregate.Repo.Pg,
  behaviour: Project.Domain.<BC>.Account.Repo,
  errors: Account.Errors,
  outbox: Account.Outbox,
  snapshot: [every: 100]
```

- Снапшот — кэш свёртки в `es_snapshots`, а не источник истины: удаление строк корректность не
  меняет, версию проверяет `append`. Инструмента очистки нет — подъём `version:` или `DELETE`.
- `get` / `get_decision` / `get_many` / `refresh` читают снапшот и хвост потока после него тем
  же одним запросом.
  Свернули у потока не меньше `every` событий — upsert после commit, вне транзакции — сразу;
  `append` снапшоты не пишет. Эта запись — наполнение кэша, наблюдаемого результата она не
  меняет: `get` остаётся читающей (`20-agreements.md`, «Разделение изменения и чтения»).
- Отказ снапшота (не читается, ключи struct не совпали, `fold/2` от него упал) — `warning` и
  полная свёртка, а не ошибка.
- Маркер снапшота — md5 модуля агрегата, кодека событий и модулей событий плюс `version:`: правка
  этих модулей сбрасывает снапшоты сама. Если `evolve` зависит от кода вне них, правка такого кода
  MUST поднимать `version:` — иначе свёртка продолжится от состояния, собранного старым кодом.

```elixir
# evolve считает лимит модулем вне агрегата, кодека и событий
def evolve(state, %Event.Deposited{payload: payload}),
  do: %{state | limit: Account.Limits.after_deposit(state.limit, payload.amount)}

# плохо — логика Account.Limits поменялась, а version: прежний: снапшоты старой логики живут дальше
snapshot: [every: 100]

# хорошо — правка Account.Limits ушла вместе с подъёмом version:
snapshot: [every: 100, version: 2]
```

Агрегат с ПДн в событиях (непустой ПДн-план хоть у одного события кодека) MAY иметь `snapshot:`,
только если все его ПДн-места, включая вложенные, — под `:aggregate_id`: снапшот — одно
ПДн-значение этого субъекта, а ПДн другого субъекта под ключом агрегата не уничтожились бы со
своим ключом (ADR-0076). У агрегата, где субъект ПДн-места — поле нагрузки или соседнее поле
структуры, снапшотов нет вовсе.

- Снапшот такого агрегата шифруется всегда: `term_to_binary` состояния целиком — через порт
  хранилища ключей, AAD — тип агрегата, id, версия и маркер; признак шифрованного снапшота входит
  в маркер. Схема `es_snapshots` и опции `snapshot:` те же (`23-personal-data.md`, «Форма в
  хранении и доставке»).
- Чтение расшифровывает снапшоты тем же вызовом `open`, что и ПДн-значения хвоста: ключ
  уничтожен — отказ снапшота на `debug` и полная свёртка с уничтоженными значениями; шифротекст не
  открылся — отказ на `warning` и полная свёртка; сбой хранилища — `{:error, _}` вызывающему.
- Запись — после commit, вне транзакции `append`: ключа нет — `seal` создаёт его своим запросом;
  `:subject_destroyed` — снапшот не пишется, лог `debug`; чтение, видевшее уничтоженный снапшот
  или ПДн-значение, запись не пытается. После уничтожения ключа поток сворачивается целиком.

Проверяется: `CompileError` в `use Core.Es.Aggregate.Repo.Pg` — `snapshot:` без `every:`, с
неизвестной опцией, `every:` не целое больше нуля, `version:` не целое или у ПДн-поля субъект —
поле нагрузки; `test/core/es/personal/snapshot_test.exs` — шифротекст в `es_snapshots`, чтение и
запись после `destroy_key/3`, подменённый шифротекст, сбой порта.

### Резервы ключей

Изменяемый уникальный ключ event-sourced агрегата (логин, название) держит резерв ключа: модуль
ключа `use Core.Es.KeyReservation` и опция `key_reservations:` репозитория. Раскладка модуля ключа
и нормы его содержимого — `deps/core/docs/rules/app/13-repos.md`, «Уникальность без индекса
состояния»; решение — ADR-0018.

```elixir
defmodule Project.Domain.<BC>.User.LoginKey do
  alias Project.Domain.<BC>.User
  alias Project.Domain.<BC>.User.Event

  use Core.Es.KeyReservation,
    scope: "user.login",
    aggregate: User,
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
  behaviour: Project.Domain.<BC>.User.Repo,
  errors: User.Errors,
  outbox: User.Outbox,
  key_reservations: [User.LoginKey]
```

- Модуль ключа называет агрегат одной опцией `aggregate:`: кодек событий и Prim идентификатора
  в `find/2` сборка берёт у агрегата. В `key_reservations:` репозитория MUST стоять ключи его
  агрегата.
- `append` пишет события и резервы одной транзакцией на `dao` команды (`repo:` репозитория):
  конкурентная команда того же потока получает `:version_mismatch`, до резервов не доходя.
  Outbox пишется на своём репозитории `Core.Config.outbox_repo/0` — отдельная настройка, из
  `repo:` не следует; при подменённом outbox-репозитории у outbox своя транзакция. Атомарность
  событий и резервов обязательна в любом случае.
- На каждое событие пачки в её порядке: `{:reserve, value}` занимает `to_key(value)` за агрегатом
  события и снимает его прежний ключ в области, ключ, уже занятый этим агрегатом, — успех;
  `:release` снимает ключ агрегата; `:keep` — без запросов. У агрегата в области один ключ.
- Пачка, где ключ освобождает один агрегат, а занимает другой, MUST идти освобождением вперёд, а
  прямой обмен ключами двух агрегатов MUST разводиться парковкой на третий ключ или разными
  пачками. Что видит шаг — moduledoc `Core.Es.KeyReservation`, «Порядок в пачке».
- Владелец резерва — `aggregate_id` без типа агрегата: в общей области агрегаты разных видов
  сталкиваются по ключу, а с общим идентификатором из ключа — делят один резерв.
- Ключ другого агрегата — `errors.domain(behaviour, code, %{scope: scope})` с `code:` модуля ключа,
  `append` откатывается. Это доменный отказ, а не конфликт: повтор команды его не снимает.
- Отказ вставки резерва, который не снял внутренний повтор, — `%Error{kind: :app}` (`ns: :es`,
  `code: :reservation_unresolved`): аномалия состязания, а не занятый ключ. Отдавать её клиенту
  как «ключ занят» MUST NOT — маппер уводит прикладную ошибку в 500 с логом (`12-errors.md`).
  Разбор отказа и почему повтор один — moduledoc `Core.Es.KeyReservation`, «Разбор отказа
  вставки». Исходы резерва считает `key_reservation.total{scope, result}` (`Core.Es.PromEx`),
  алерт на `:unresolved` — `EsKeyReservationUnresolved` (`21-observability.md`, «Рекомендованные
  алерты»).
- Поиск агрегата по ключу («найти или создать») MUST идти через `find(value, context)` модуля
  ключа → `Agg.ID.t() | nil`, а не через read-модель: её пишет проекция асинхронно.
- Таблица — `es_key_reservations`, DDL — `Core.Es.KeyReservation.Migration`.

```elixir
# плохо — «найти или создать» по read-модели: логин, записанный секунду назад, не найдётся
case @read_repo.get_by_login(login, context) do
  {:ok, user} -> {:ok, user.id}
  {:error, %Error{code: :not_found}} -> create(login, context)
end

# хорошо — резерв пишется в транзакции команды, find видит его сразу после commit
case User.LoginKey.find(login, context) do
  %User.ID{} = id -> {:ok, id}
  nil -> create(login, context)
end
```

Проверяется: `CompileError` в `use Core.Es.KeyReservation` — опции, `aggregate:` не event-sourced
агрегат, `code: :version_mismatch`; в `use Core.Es.Aggregate.Repo.Pg` — `aggregate:` модуля ключа
не агрегат репозитория, в `errors:` нет clause `code:`, область повторяется; предупреждение на
строке `use` модуля ключа — событие кодека агрегата без clause `reservation/1`, опечатка в поле
несуженной нагрузки (`make consumer-check`); порядок шагов пачки —
`test/core/es/key_reservation_test.exs`, describe «резерв».

Ключ, значение которого — ПДн (email, телефон), MUST объявляться модулем ключа `personal: true`
(`23-personal-data.md`; решение — ADR-0077): в `key` строки ложится индекс, который считает порт
хранилища ключей над областью и частями `to_key/1`, а не значение. Остальное — как у ключа без
флага.

- `find/2` ищет по открытому значению и отдаёт `Agg.ID.t() | nil`; сбой хранилища ключей —
  `Core.Exc`, как сбой базы под его SQL.
- `append` считает индексы всех шагов `{:reserve, value}` пачки одним вызовом порта до записи
  резервов. Сбой хранилища — `{:error, %Error{kind: :app}}`: транзакция откатывается, и
  `Core.Es.Transact` этот отказ не повторяет.
- `{:reserve, value}` с Prim `personal: true` у модуля без флага — `ArgumentError` на `append`;
  Prim, вложенный в значение, проверка не видит.
- Резерв субъекта снимает событие агрегата-владельца с ответом `:release` в транзакции
  уничтожения ключа субъекта: `destroy_key/3` резервы не трогает
  (`deps/core/docs/rules/app/23-personal-data.md`, «Usecase уничтожения»).
- Флаг ставится только на область без записанных резервов
  (`deps/core/docs/rules/app/13-repos.md`, «Уникальность без индекса состояния»).

```elixir
# плохо — email в резерве открытым: остаётся в копиях и WAL-архиве и после снятия
use Core.Es.KeyReservation,
  scope: "user.email",
  aggregate: User,
  code: :email_taken

# хорошо
use Core.Es.KeyReservation,
  scope: "user.email",
  aggregate: User,
  code: :email_taken,
  personal: true
```

Проверяется: `CompileError` в `use Core.Es.KeyReservation` — `personal:` не boolean;
`test/core/es/personal/key_reservation_test.exs` — индекс в строке, `find/2`, занятость,
`:release` в транзакции `destroy_key/3`, `ArgumentError`;
`test/core/es/personal/key_reservation_failure_test.exs` — сбой хранилища ключей на `append` и
`find/2`.

### Транзакция команды (`Core.Es.Transact`)

Команда event-sourced агрегата, написанная телом usecase, MUST идти через
`Core.Es.Transact.run/2`, а не через `Core.DAO.Transact.run/3`: отказ хранилища снимается
только повтором, и обёртка повтора в приложении MUST NOT — она уже есть здесь. Команда
state-stored агрегата MAY идти тем же путём (`14-events-outbox.md`). Опции, исходы и
классификация — moduledoc `Core.Es.Transact`, обоснование —
`docs/adr/0019-retry-by-write-refusal-source.md`.

- Повторяется отказ хранилища — `:version_mismatch` с `source: :storage` в detail — при **любой**
  ожидаемой версии: чтение по этой версии прошло, значит вызывающий видел актуальное состояние, а
  голова потока бывает ровно там, где он её видел
  (`docs/adr/0008-shared-event-table-xid8-position.md`, «Цена»). Настоящий конфликт отдаст 412
  от сверки одной транзакцией позже.
- Сверка ожидаемой версии — `source: :expected` — MUST NOT повторяться: клиент видел устаревшее
  состояние. Ожидаемая версия в решении о повторе не участвует: сверка при `:current` невозможна,
  значит любая сверка — уже явная версия.
- Колбэк и всё тело MUST быть идемпотентными: повтор зовёт их заново, включая сопутствующие
  записи.
- Классификация по detail, а не по месту вызова: отказ соседнего потока в теле команды
  повторяется так же, как отказ своего.
- `dao:` — репозиторий транзакции и проверки «вне транзакции»; по умолчанию
  `Core.Config.dao/0`, прочитанный в рантайме вызова. Владелец `dao` команды — реализация
  репозитория: процесс агрегата передаёт `dao:` из её конфигурации (`__es_read_cfg__/0`), поэтому
  чтение, `append`, guard и повтор смотрят на один репозиторий (ADR-0095). `run/2` — единственный
  публичный вход; `run_counted/2` (`{результат, число повторов}`) — внутренний вход библиотеки
  (`@doc false`), его берёт процесс агрегата для своего telemetry-измерения.

```elixir
# плохо — повтор по ожидаемой версии: отказ соседнего потока отдаст клиенту 412
Transact.run(DAO, fn ->
  with {:ok, {events, _account}} <- @repo.get_decision(id, version, context, decide),
       :ok <- @repo.append(events, context),
       do: Notifications.enqueue(events, context)
end)

# хорошо — повтор по источнику отказа
Core.Es.Transact.run(fn ->
  with {:ok, {events, _account}} <- @repo.get_decision(id, version, context, decide),
       :ok <- @repo.append(events, context),
       do: Notifications.enqueue(events, context)
end)
```

Проверяется: `test/core/es/transact_test.exs`; ложный отказ стража на живых соперниках —
`test/core/es/store_race_test.exs`.

### Аннотация `@transact` (`Core.Transact`)

Функция usecase SHOULD нести аннотацию `@transact` вместо ручного `Core.Es.Transact.run/2`:
это тот же `run/2` с теми же опциями и повтором, а тело MAY остаться `with`. Ручной `run/2`
MAY, в том числе телом функции: перевод потребителя не обязателен; если транзакция сейчас
завёрнута в `bind` — `20-agreements.md`, «Вложенные колбэки: `bind`». `use Core.Transact`
ставит движок `Core.DefAnnotation` (ADR-0102); runtime один — `run/2` («Транзакция команды»
выше), `Core.Transact` — только владелец аннотации (ADR-0105).

```elixir
defmodule Project.Domain.<BC>.<Aggregate>.Take do
  use Core.Transact

  @transact []
  def run(id, version, command, %Context{} = context) do
    with {:ok, {events, _agg}} <-
           @repo.get_decision(id, version, context, &<Aggregate>.execute(&1, command)),
         do: @repo.append(events, context)
  end
end

# state-stored — чтение и запись в теле одной аннотированной функции
defmodule Project.Domain.<BC>.<Aggregate>.Rename do
  use Core.Transact

  @transact []
  def run(id, version, name, %Context{} = context) do
    with {:ok, agg} <- @repo.get(id, version, context),
         {:ok, agg} <- <Aggregate>.rename(agg, name, context),
         do: @repo.update(agg, context)
  end
end
```

При `repo:` у write-репозитория тот же модуль задаётся аннотации:
`@transact dao: Project.Infra.DAO`.

- Значение — литеральный keyword опций `run/2`: `@transact []` (дефолт), `@transact retries: 5`,
  `@transact dao: Project.Infra.DAO`; оба ключа вместе. Голый `@transact` аннотацией не является.
- Значение проверяется на сборке той же схемой, что runtime: не-keyword, неизвестный ключ и
  `retries: 0` — `CompileError`. Опции относятся к функции (имя и арность), не к клаузе.
- Виды — `def` и `defp`; `@doc` у `defp` не требуется. Порядок `use`: `Core.Options` →
  `Core.Otel.Span` → `Core.Transact` — опции проверяются до транзакции, span один на команду и
  покрывает все повторы.
- Семантика наследуется от `run/2`: опции, исходы, повтор и запрет вложенного вызова —
  moduledoc `Core.Transact`. Классификация отказов — «Транзакция команды» выше: повторяется
  только `source: :storage`; `source: :expected`, `source: :address`, detail без `source:` и
  `reason` не `%Error{}` — как есть.
- Аннотируется usecase, не repo-функция: `insert`/`update`/`persist` сами открывают вложенную
  транзакцию на том же соединении, и аннотация над ними её только дублирует. `Agg.Process.execute`
  и другой код, уже вызывающий `Es.Transact`, аннотировать MUST NOT: вложенный вызов —
  `ArgumentError`.
- State-stored: `get` → мутация → `update`/`save` в теле аннотированной функции
  (`20-agreements.md`, «Load/save агрегата — в одной функции»); `insert`/`update`/`persist`
  открывают вложенную транзакцию на том же соединении, after-commit хуки срабатывают на внешнем
  commit. При `repo:` у write-репозитория `dao:` аннотации MUST совпадать с ним; `delete` своей
  транзакции не открывает — аннотация делает чтение и удаление атомарными.
- `outbox: :none` отключает только публикацию: поток событий и отказ хранилища остаются.

Проверяется: `test/core/transact_test.exs` — транзакция, исходы, повтор, `dao:`, `defp` и клаузы,
state-stored, слои и отказы сборки.

### Процесс агрегата

Команду одного event-sourced агрегата MAY исполнять `Agg.Process.execute` вместо тела usecase
`get_decision` → `Agg.execute/2` → `append`. Модуль `use Core.Es.Aggregate.Process, repo: Agg.Repo`
лежит рядом с репозиторием (`<aggregate>/process.ex`), реализация `repo:` резолвится по
конвенции («DI»), элемент `{Agg.Process, opts}` с `enabled:` ставит дерево потребителя (список и
опции — `deps/core/docs/rules/app/17-otp-concurrency.md`, «Проекции и процессы агрегата»). Опции,
исходы и наблюдаемость — moduledoc `Core.Es.Aggregate.Process`.

```elixir
defmodule Project.Domain.<BC>.Account.Process do
  use Core.Es.Aggregate.Process,
    repo: Project.Domain.<BC>.Account.Repo
end

# usecase — транзакцию открывает execute
Account.Process.execute(id, version, command, context, fn events ->
  Notifications.enqueue(events, context)
end)
```

- `execute` — изменяющая, `Result.t(Version.t() | nil)`:
  `get_decision(id, version, context, &Agg.execute(&1, command))` → `append` → `fun.(events)`
  одной транзакцией `dao` конфигурации реализации репозитория (`repo:` → `__es_read_cfg__/0`;
  ADR-0095); процесс на id (`enabled: true`), закэшировав заведённый
  агрегат, вместо `get_decision` дочитывает хвост `refresh(state, version, context)` от
  состояния последнего commit. При `enabled: false` команда
  идёт тем же путём в вызывающем процессе, без процесса на id. Команда одна (ADR-0087).
- Процесс на id агрегата с ПДн в событиях (непустой `__es_personal__/0` у кодека) держит состояние
  не дольше `state_max_age:` — опции старта в мс, по умолчанию 300 000; `:infinity` — отказ старта.
  Возраст считается от последнего полного `get_decision`, `refresh` его не обновляет; состояние
  старше предела выбрасывается, и команда идёт полным `get_decision`. Без команд процесс уходит,
  как только состояние устарело: таймаут процесса — меньшее из `idle_timeout:` и остатка до
  предела. У агрегата без ПДн — `:infinity`, кеш бессрочный. Зачем — `23-personal-data.md`,
  «Состояние в памяти».
- Отчёт о падении и `:sys.get_status/1` процесса на id агрегата с ПДн (`format_status/1`) скрывают
  состояние и последнее сообщение, `reason` и стек — как есть: граница — `21-observability.md`,
  «Персональные данные в выводе».
- Успех — версия агрегата после commit, в том числе после повторов: результат собственного
  выполнения команды (`20-agreements.md`, «Разделение изменения и чтения (CQS)»), по ней граница
  отвечает 202 и клиент шлёт следующий `If-Match` (`deps/core/docs/rules/app/15-web-api.md`,
  «Ожидание проекции»). Команда без событий версию не меняет, на пустом потоке — `{:ok, nil}`.
  Состояние агрегата наружу не уходит.
- Колбэк `fun.(events)` → `:ok | {:error, _}` — сопутствующие записи (Oban, `DAO`) в транзакции
  команды, под ограничениями `Transact.run` (`20-agreements.md`, «Разделение изменения и
  чтения»): отказ колбэка откатывает и события, при повторе колбэк зовётся заново.
- Дедлайн `timeout:` действует в обоих режимах; истёкший дедлайн — ожидаемый исход
  `{:error, %Error{kind: :app, ns: :es, code: :deadline_exceeded}}` с detail
  `%{aggregate_id: <дамп>, phase: :queue | :read | :commit}` (ADR-0096). После дедлайна нет ни
  чтения, ни записи, ни commit: проверка до чтения не даёт стартовать повтору после отказа
  записи, проверка перед commit откатывает транзакцию. Просрочка в очереди процесса на id
  отвечает `phase: :queue`, а не молчаливым дропом; `GenServer.call` ждёт дедлайн плюс запас
  1 000 мс. Exit вызывающему остаётся только за смертью процесса.
- Исключение в `decide`, `evolve` или колбэке — не исход команды и в её контракт не входит: при
  `enabled: false` — raise в вызывающем, при `enabled: true` — exit. Транзакция откатывается,
  событий нет, следующая команда работает; usecase такие исключения не ловит.
- Ошибка колбэка `{:error, reason}` возвращается вызывающему как есть, без обёртки.
- Дерево остановлено при `enabled: true` — `RuntimeError` «дерево остановлено», а не exit из
  старта дочернего процесса; при `enabled: false` команда работает и без дерева.
- Отказ хранилища (`source: :storage`) повторяется новой транзакцией до `retries:` при любой
  ожидаемой версии, в том числе пришедший из колбэка, — `execute` идёт через `Core.Es.Transact`
  («Транзакция команды»). Сверка ожидаемой версии (`source: :expected`) — `:version_mismatch` без
  повтора: клиент видел устаревшее состояние, и повтор его не исправит. Пустой поток при
  `%Version{}` — по правилу `get_decision` («Write event-sourced агрегата»): ошибка `decide` или
  `:version_mismatch` с `actual: nil`, тоже без повтора.
- Резервы ключей `key_reservations:` пишет `append` репозитория и на этом пути: они идут в той же
  транзакции и на том же `dao`, что события команды (не `Core.Config.dao/0`); ставить резерв в
  колбэке MUST NOT («Резервы ключей»).
- Внутри `Transact.run` MUST NOT вызываться: транзакцию открывает сам `execute`, и откат его
  попытки отменил бы внешнюю (`ArgumentError`; `20-agreements.md`, «Разделение изменения и
  чтения (CQS)»). Проверка смотрит на `dao` реализации репозитория, а не на `Core.Config.dao/0`
  (ADR-0095).
- Команда на несколько агрегатов MUST идти путём usecase → repo: процесс исполняет команду одного
  агрегата, а атомарность нескольких `append` даёт только одна транзакция usecase
  («Load/save агрегата — в одной функции», `20-agreements.md`).

```elixir
# плохо — две команды процессов в транзакции usecase: ArgumentError, а атомарности нет и так
Transact.run(DAO, fn ->
  with {:ok, _version} <- Account.Process.execute(from, :current, withdraw, context),
       do: Account.Process.execute(to, :current, deposit, context)
end)

# хорошо — команда на два агрегата: usecase → repo одной транзакцией
Core.Es.Transact.run(fn ->
  pairs = [{from, :current}, {to, :current}]

  with {:ok, [source, target]} <- @repo.get_many(pairs, context),
       {:ok, {withdrawn, _source}} <- Account.execute(source, withdraw),
       {:ok, {deposited, _target}} <- Account.execute(target, deposit) do
    @repo.append(withdrawn ++ deposited, context)
  end
end)
```

## Хранилище событий (`Core.Es.Store`)

Хранилище событий одно на приложение — таблица `es_events`, DDL — `Core.Es.Migration`; общее для
event-sourced и state-stored агрегатов. Поток — тип агрегата (`type:` кодека событий) и
`aggregate_id`, таблицы потоков нет; своей таблицы событий (`<aggregate>_events`) и модуля
`<Aggregate>.Event.Repo` у агрегата MUST NOT. Глобальная позиция — пара `(xid, number)`:
сортировать события по одному `number` MUST NOT, номер выдаётся до commit. Решение и цена —
`docs/adr/0008-shared-event-table-xid8-position.md`.

`Core.Es.Store.append(event_codec, events, context, mismatch, opts)` пишет пачку событий нескольких
потоков одного типа агрегата в транзакции `dao` вызывающего (`opts`, по умолчанию
`Core.Config.dao/0`; репозиторий агрегата передаёт `dao` из своей конфигурации). Пачка
отвергается, если хоть одно событие не прошло проверку:

| Проверка | Отказ |
|---|---|
| unique `(aggregate_type, aggregate_id, aggregate_version)` | версия занята конкурентной записью |
| страж `xid` | в потоке есть событие транзакции с `xid` больше текущей — иначе выдача по позиции переставила бы версии потока |
| `continuous?: true` (`Es.Aggregate.Repo.Pg`) | первая версия потока в пачке не равна наибольшей версии потока + 1 (у пустого — не 1) |

- `Core.Es.Store.append` и запись пачки builder'ов `Core.Es.Store.Write.append/4` MUST NOT
  вызываться вне write-builder'ов библиотеки (`use Core.Repo.Pg.StateStored`,
  `use Core.Es.Aggregate.Repo.Pg`; `Store.append` — ещё и из `Core.Es.Store.Write`), уничтожения
  ключа субъекта `Core.Es.Personal.destroy_key/3` и тестов самого `Core.Es.Store`; MAY — тестовые
  дублёры в `test/support`. Usecase читает поток только через `page_stream/4` репозитория агрегата
  («Страница потока»).
- Тип агрегата `"core.subject"` зарезервирован библиотекой: поток субъекта с событием уничтожения
  ключа пишет `destroy_key/3` кодеком `Core.Es.Personal.Event.Codec` (фасад — только для вложенных
  Prim, в его `plugins:` кодека нет), и кодек с этим `type:` вне библиотеки — `CompileError` сборки
  кодека (`23-personal-data.md`, «Уничтожение ключа субъекта»).
- Любой отказ проверки — `{:error, mismatch.(detail)}` с detail
  `%{aggregate_id, expected, actual, source: :storage}`: ns и код ошибки задаёт вызывающий
  write-репозиторий (`errors.domain(behaviour, :version_mismatch, _)`), а не хранилище. `source:`
  ставится здесь и только здесь — это единственная точка `:storage` в библиотеке.
- ПДн-значения пачки `append` шифрует перед вставкой одним вызовом `seal` хранилища ключей. Его
  отказ (`:subject_destroyed`, сбой хранилища) уходит вызывающему как есть, без `mismatch`, и
  `Es.Transact` его не повторяет (`23-personal-data.md`, «Форма в хранении и доставке»).
- Отказ не переводит транзакцию в aborted, но события, прошедшие проверки, к нему уже записаны:
  write-builder MUST возвращать `{:error, _}` от `append` из `Transact.run`, откатывая транзакцию.
- Версии потока в пачке не по возрастанию (с `continuous?: true` — не подряд) и событие не из
  `tags:` кодека — исключение, а не `:version_mismatch`: это ошибка программиста.
- Схема `es_events` в `Core.Es.Migration` меняется только аддитивно — новая nullable-колонка,
  новый индекс `concurrently`; переименование и удаление колонок, изменение семантики нагрузки
  MUST NOT: таблица append-only с исторической нагрузкой, а у потребителя её DDL накатывает его
  собственная миграция (`deps/core/docs/rules/app/18-migrations.md`, «Таблицы библиотеки»).
- Аддитивное изменение MUST быть отдельной идемпотентной функцией `Core.Es.Migration`
  (`add_if_not_exists`): `up/0` зовёт её же, а выкаченная база — своей миграцией. Так заведены
  колонки операции, сеанса и основания — `add_operation_columns/0`: nullable `binary_id` без
  индексов (ADR-0081).
- Операцию, сеанс и основание `append` из `%Context{}` MUST NOT брать: события приходят к нему уже
  с ними от write-builder'а (`14-events-outbox.md`, «Операция, сеанс инициатора и основание»).
  Строка хранилища, страница потока и пачка проекции отдают их в событии.

```elixir
# плохо — отказ проглочен: транзакция закоммитит строку агрегата и часть пачки
with {:ok, _} <- Repo.Pg.update(@pg, written, context, opts) do
  _ = Store.append(@event_codec, events, context, &version_mismatch/1)
  Config.outbox_repo().append(records, context, opts)
end

# хорошо — `{:error, _}` выходит из `Transact.run` и откатывает транзакцию
with {:ok, _} <- Repo.Pg.update(@pg, written, context, opts),
     :ok <- Store.append(@event_codec, events, context, &version_mismatch/1) do
  Config.outbox_repo().append(records, context, opts)
end
```

## Страница потока

`@repo.page_stream(id, limit, offset, context)` →
`Result.t(Pagination.Result.t(Es.Event))` — страница потока одного агрегата: по
возрастанию `aggregate_version`, `total` — весь поток. Её генерирует write-репозиторий агрегата
любого вида: `use Core.Es.Aggregate.Repo.Pg` (колбэк `use Core.Es.Aggregate.Repo`) и
`use Core.Repo.Pg.StateStored` (по `event_codec:`). Тип агрегата и семейство событий — из кодека
агрегата, `context` не используется. Читающий usecase зовёт её у репозитория, мимо ReadRepo. В
именах и текстах библиотеки — «страница потока» / «чтение потока»; называть поток «историей»
MUST NOT: «история» — имя экрана у потребителя (`CONTEXT.md`, «Поток событий»).

- Голова принимает только `%Agg.ID{}`, результат сужен до `{:ok, %Pagination.Result{}}`: ID другого
  агрегата, опечатка в поле страницы и невозможная clause — предупреждение при сборке. Реализацию
  `Core.Es.Store.read_stream/5` (`@doc false`) звать из usecase MUST NOT: кодек и ID в ней —
  параметры, сборка их не сверяет, и ID другого агрегата молча даёт пустую страницу.
- `page_stream` доступ не проверяет и `:not_found` не отдаёт: пустой поток — страница с
  `total: 0`. Читающий usecase MUST до чтения проверить права по `Context`, а существование
  агрегата — авторитетным для этого агрегата источником
  (`deps/core/docs/rules/app/13-repos.md`, «Страница потока»).
- Элемент страницы — `Es.Event`, а не View (отступление от «Read (`<Aggregate>.ReadRepo`)»): Prim
  события не ужесточается, и проверенное на записи событие грузится —
  `docs/adr/0010-event-evolution-tag-upcast.md`. Наружу событие отдаёт презентер:
  `OutCodec.dump` → `Es.Event.Codec.to_fields/1`.
- Строки грузятся фасадом с апкастом; первая ошибка `load` (`:unknown_event_type`,
  `:invalid_envelope`) — `{:error, _}` на всю страницу. Событие не пропускается: иначе `total`
  разойдётся со страницей.
- ПДн-значения страницы расшифровываются до апкаста; сбой хранилища ключей,
  `:unreadable_personal_value` и `:upcast_raised` — тоже `{:error, _}` на всю страницу
  (`23-personal-data.md`, «Форма в хранении и доставке»).
- Поток нескольких агрегатов или типов на одном экране хранилище не даёт: это проекция потребителя
  и ReadRepo над её read-моделью, фильтры и построчный ACL — там же.

```elixir
# плохо — чтение по голому id: наружу уходит страница чужого или удалённого агрегата
def history(%Agg.ID{} = id, limit, offset, %Context{} = context),
  do: @repo.page_stream(id, limit, offset, context)

# хорошо — права и существование агрегата (здесь авторитетна строка ReadRepo) проверены до чтения
def history(%Agg.ID{} = id, limit, offset, %Context{} = context) do
  with {:ok, _view} <- @read_repo.get(id, :current, context) do
    @repo.page_stream(id, limit, offset, context)
  end
end

# плохо — реализация хранилища: ID другого агрегата собирается и молча даёт пустую страницу
Core.Es.Store.read_stream(Agg.Event.Codec, other_id, limit, offset, context)

# хорошо — репозиторий агрегата: на ID другого агрегата сборка даёт
# warning: incompatible types given to Project.Domain.<BC>.<Aggregate>.Repo.Pg.page_stream/4
@repo.page_stream(id, limit, offset, context)
```

Проверяется: предупреждение при сборке вызывающего — ID другого агрегата, опечатка в поле страницы,
невозможная clause по результату `page_stream/4` репозитория event-sourced агрегата
(`make consumer-check`).

## Состояние на версии

Копию event-sourced агрегата или его полей на момент события MUST NOT хранить рядом с документом:
состояние по адресу версии `{id, N}` сворачивает пара модулей read-пути, а наружу уходит только
представление.

Свёртка до версии идёт одним внутренним движком библиотеки `Core.Es.Aggregate.Load.Engine`;
наружу он не выходит, звать его из кода потребителя MUST NOT.

```elixir
defmodule Project.Domain.<BC>.<Aggregate>.<Purpose>.View do
  use Core.View,
    fields: [...]
end

defmodule Project.Domain.<BC>.<Aggregate>.<Purpose>.ReadRepo do
  use Core.Es.Aggregate.ReadRepo,
    repo: Project.Domain.<BC>.<Aggregate>.Repo,
    view: Project.Domain.<BC>.<Aggregate>.<Purpose>.View
end

defmodule Project.Domain.<BC>.<Aggregate>.<Purpose>.ReadRepo.Pg do
  use Core.Es.Aggregate.ReadRepo.Pg,
    behaviour: Project.Domain.<BC>.<Aggregate>.<Purpose>.ReadRepo,
    to_view: &Project.Domain.<BC>.<Aggregate>.<Purpose>.View.from_state/1
end
```

- `repo:` — behaviour write-репозитория event-sourced агрегата; агрегат, кодек событий,
  снапшоты и каталог ошибок реализация берёт у него по конвенции `<Behaviour>.Pg` («DI»).
  State-stored агрегат — `CompileError`: его источник истины — строка, свёртки нет.
- `view:` — `use Core.View`; `to_view:` — захват функции арности 1 `%Agg{} → %View{}`. `%Agg{}`
  потребитель видит только аргументом `to_view`; наружу — `%View{}` или `{:error, %Error{}}`.
- Имя — по назначению в каталоге агрегата: `<Aggregate>.<Purpose>.ReadRepo` / `.View` (SHOULD),
  чтобы не конфликтовать с проецируемой `<Aggregate>.ReadRepo` / `<Aggregate>.View`.

| Функция | Возврат | Исходы |
|---|---|---|
| `get_at(id, version, context)` | `Result.t(View.t())` | версия есть в потоке, включая голову, — `%View{}` состояния, свёрнутого до неё включительно; версия за головой или пустой поток — `:version_mismatch` с detail `%{aggregate_id, expected, actual, source: :address}` (`actual: nil` у пустого); `:current` вместо `%Version{}` — `FunctionClauseError` |
| `get_many_at(pairs, context)` | `Result.t([View.t()])` | представления в порядке пар `{%ID{}, %Version{}}`, включая разные версии одного id и повтор пары; `[]` — `{:ok, []}` без запросов; все адреса за головой потоков и пустые потоки — одна `:version_mismatch` со списком detail `source: :address` в порядке пар; элемент не пара (`:current`, чужой id) — `FunctionClauseError` |

- Пакет `get_many_at` читает поток каждого уникального id один раз до наибольшей версии его пар;
  состояние снимается на каждой запрошенной версии, поэтому запрос один на пакет, а не на пару.
  Снапшот потока — только не выше наименьшей версии его пар, иначе поток читается с начала.
  Уникальна пара `{id, N}`, а не id: одинаковые пары разрешены и дают одинаковые `%View{}`.
  `load` на пакет — только у непустого: `[]` — `{:ok, []}` без запросов и без telemetry.

- Состояние на версии MUST NOT кешировать ни библиотеке, ни потребителю: после уничтожения ключа
  субъекта (`Core.Es.Personal.destroy_key/3`) кеш отдал бы ПДн-значение, которое поток уже не
  открывает. Хранят адрес версии, а читают по нему каждый раз.
- Снапшот write-репозитория (`snapshot:`) — только начало свёртки: версия не выше `N` — свёртка
  идёт от снапшота (telemetry `[:es, :aggregate, :fold]`, `snapshot: :hit`), версия выше `N` —
  снапшот пропускается и поток читается с начала (`:miss`). Чтение снапшоты MUST NOT писать:
  `get_at` / `get_many_at` не затирают свежий снапшот старым состоянием и не шлют
  `[:es, :snapshot, :write]`.
- Зашифрованный снапшот агрегата с ПДн (все места под `:aggregate_id`) читается тем же путём, что
  `get`: уничтоженный ключ субъекта не восстанавливает значение, а чтение не пишет новый снапшот.
- Чтение MUST NOT звать внутри `Es.Transact.run` / `Transact.run`: `opts` — опции запроса,
  транзакционных нет, и чтение не втягивается в транзакцию команды и её повторы.
- Доступ не проверяется и `:not_found` нет, как у страницы потока: права по `Context` решает
  читающий usecase до чтения.
- Отказ `source: :address` — не гонка записи: `Es.Transact` повторяет только `source: :storage`.
- Telemetry — `[:es, :aggregate, :load]` и `[:es, :aggregate, :fold]`, у обоих событий `op:
  :get_at` / `:get_many_at`; у пакета один `load` на вызов (`streams` — число уникальных id) и
  `fold` на каждый поток; span'а нет.

```elixir
# плохо — состояние на версии в кеше: после уничтожения ключа вернётся ПДн-значение
Cache.put({:account_at, id, version}, state)

# хорошо — хранится адрес версии, View читается по нему
Cache.put({:account_version, id}, version)
{:ok, view} = @read_repo.get_at(id, version, context)
```

Проверяется: `test/core/es/aggregate/read_repo/pg_test.exs` и
`test/core/es/aggregate/read_repo/snapshotted_test.exs` — контракт `get_at` / `get_many_at` через
базу, в том числе порядок и повторы пар, один поток на id, чтение от снапшота не выше наименьшей
версии пакета и без его записи; `CompileError` в `use Core.Es.Aggregate.ReadRepo` — `repo:` не
behaviour event-sourced агрегата, `view:` не `use Core.View`, неизвестные и недостающие опции; в
`use Core.Es.Aggregate.ReadRepo.Pg` — `behaviour:` не `use Core.Es.Aggregate.ReadRepo`, `to_view:`
не захват функции арности 1, неизвестные и недостающие опции.

## Наименование

Имена схем и таблиц, ключи и soft delete — `deps/core/docs/rules/app/13-repos.md`,
«Наименование»; таблицы библиотеки — `es_events` и `es_snapshots` («Хранилище событий»,
«Снапшоты»), колонки задаёт `Core.Es.Migration`; `es_key_reservations` («Резервы ключей») —
`Core.Es.KeyReservation.Migration`.

## DI

Реализация репозитория выводится из имени behaviour по конвенции **`<Behaviour>.Pg`**.
Ключ в конфигурации нужен только тому, кто подменяет реализацию. Мотивация и цена —
ADR-0006.

Call site MUST резолвить реализацию через `Core.Config.repo!/1`; прямой
`Application.compile_env!/2` на доменный behaviour — MUST NOT (две легальные формы
возвращают тот же разнобой, только в коде вместо конфига):

```elixir
alias Core.Config

require Config

@repo Config.repo!(Project.Domain.<BC>.<Aggregate>.Repo)
```

Реализация репозитория MUST лежать в `<Behaviour>.Pg` — та же раскладка, что задаёт
`deps/core/docs/rules/app/13-repos.md`, «Раскладка». Нестандартная реализация объявляется в
app-env **потребителя**, под именем приложения из `config :core, otp_app:`
(`10-architecture.md`):

```elixir
# config/config.exs потребителя — только при подмене
config :project, Project.Domain.<BC>.<Aggregate>.Repo,
  Project.Domain.<BC>.<Aggregate>.Repo.Memory
```

Модуль-реализация проверяется на компиляции call site — и выведенный по конвенции, и
заданный ключом: отсутствие даёт `CompileError`, а не `UndefinedFunctionError` на первом
вызове. Цена — ребро в графе компиляции call site → реализация.

Аргумент `repo!/1` MUST быть литералом модуля: имя реализации вычисляется на компиляции, и
переменная (например, цикла) ему не годится — таблица реализаций выписывается поимённо.

```elixir
# плохо — переменная цикла: имя `<Behaviour>.Pg` на компиляции не вычислить
for behaviour <- [Order.Repo, Invoice.Repo], do: Config.repo!(behaviour)

# хорошо
@order_repo Config.repo!(Project.Domain.Orders.Order.Repo)
@invoice_repo Config.repo!(Project.Domain.Orders.Invoice.Repo)
```

Инфраструктурный репозиторий самой библиотеки живёт по той же конвенции:
`Core.Config.outbox_repo/0` (`config :core, Core.Outbox.Repo` — только при подмене).

Норму проверяет линтер библиотеки в режиме потребителя — ключ `<...>.Repo` в `compile_env`
и есть связывание руками (прочие ключи-модули — обычная конфигурация, линтер их не трогает):

```bash
elixir deps/core/scripts/boundary_lint.exs --consumer lib test
```

## Тесты

Тесты репозиториев — `19-testing.md`.

## Связанные правила

- Архитектура — `10-architecture.md`; usecases приложения —
  `deps/core/docs/rules/app/10-architecture.md`
- Ошибки — `12-errors.md`
- События и outbox flush — `14-events-outbox.md`
- Кеш ReadRepo — `deps/core/docs/rules/app/16-caching.md`
- Миграции таблиц — `deps/core/docs/rules/app/18-migrations.md`
- Тесты репозиториев — `19-testing.md`
- Load/save в одной функции — `20-agreements.md`
