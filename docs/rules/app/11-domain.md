# Домен приложения

- **Область.** `lib/project/codec/**`, `lib/project/domain/**`: профили и фасады Codec, реестр
  плагинов, агрегаты и их Prim, справочники, сборка `%Context{}`.
- **Читать перед.** Новым Prim, Enum, кодеком или агрегатом; правкой профилей Codec и реестра
  плагинов; правкой `ContextFactory`; новым событием у приложения, отдающего сведения событий.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Контракты `Core.Prim`, `Core.Enum`, `Core.Codec.*`, `Core.View`, `Core.Es.Aggregate`,
`Core.Es.Cmd`, `Es.Event`, `Version` и `Context` нормирует `deps/core/docs/rules/11-domain.md`:
там опции макросов, конвейер `cast → mutate → validate`, приоритеты dump/load, формы `decide` /
`evolve` и требования к описанию значений enum.
Здесь — как это собирается в приложении.

## Профили Codec

Профилей Prim — ровно два, оба объявлены `use Core.Codec`:

| Профиль | Где применяется | Что задаёт |
|---|---|---|
| `Project.Codec.Prim.Internal` | БД, outbox, MQ, события | форму хранения: `uuid: :full`, `datetime: :datetime`, `datetime_tz: "Etc/UTC"`, `date: :date`, `decimal: :decimal` |
| `Project.Codec.Prim.External` | HTTP JSON | форму контракта: `uuid: :hex`, `datetime: :iso8601`, `datetime_tz: :app` либо `:keep`, `date: :iso8601`, `decimal: :string` |

- Момент времени MUST храниться в UTC, а наружу уходить в зоне приложения либо как записан
  (`datetime_tz:` внешнего профиля) — но не наоборот: приложение с локальной зоной в БД
  нельзя перевезти между площадками.
- Профиль SHOULD NOT переопределять `dump/1` и `dump_kind/2`: доменные значения укладываются
  в builtin-форматы. Переопределение plain-kind MUST быть идемпотентным — на read-пути оно
  ложится на значение, уже прошедшее dump (`deps/core/docs/rules/11-domain.md`).
- Третий профиль — признак того, что различие принадлежит не транспорту, а форме конкретного
  ответа: его место в презентере (`15-web-api.md`), а не в новом профиле.

## Фасады и реестр плагинов

Фасады — `Project.Codec.Internal` (алиас `InCodec`) и `Project.Codec.External` (`OutCodec`); список
плагинов у них **общий** — `Project.Codec.plugins/0`.

- Плагины контекста MUST объявляться в его оглавлении (`10-architecture.md`,
  «Модуль-оглавление») функцией `codec_plugins/0`, а `Project.Codec.plugins/0` MUST склеивать их из
  списка контекстов: новый кодек правит свой контекст, а не центральный список. Склейка идёт на
  компиляции фасада и правки библиотеки не требует; правка оглавления перекомпилирует фасад.
- Новый entity-кодек (`use Core.Codec.Plugin`) MUST попадать в `codec_plugins/0` своего
  контекста: фасад диспетчеризуется клоузами на модуль, и у незарегистрированного плагина их нет —
  `dump/1` его значения даёт предупреждение при сборке и `FunctionClauseError`, `load/2` —
  `ArgumentError` (`deps/core/docs/rules/11-domain.md`, «Codec (Prim и Entity)»).
- В реестре MUST быть `Core.Outbox.Codec` — иначе запись outbox не сериализуется. Плагин
  библиотеки ни одному контексту не принадлежит: его добавляет `Project.Codec.plugins/0`.
- Вложенная сущность агрегата — тоже плагин реестра, а не приватный хелпер внутри кодека
  агрегата: иначе её форму нельзя ни переиспользовать, ни покрыть round-trip-тестом.
- Кодеки представлений (`<Aggregate>.View.Codec`) генерирует `use Core.View`, кодеки событий —
  `use Core.Es.Event.Codec`; оба объявляются в `codec_plugins/0` наравне с остальными.
- Вызовы идут **только** через фасад: `codec.dump(value)` внутри плагина, `InCodec` / `OutCodec`
  снаружи. Обращение к соседнему `*.Codec` напрямую — MUST NOT
  (`deps/core/docs/rules/11-domain.md`, «Dump/load только через фасад»).

Объявление в оглавлении — пример `10-architecture.md`, «Модуль-оглавление»; склейка:

```elixir
# lib/project/codec.ex — склейка контекстов и плагин библиотеки
@plugins [
  Core.Outbox.Codec | Project.Domain.Orders.codec_plugins() ++ Project.Domain.Billing.codec_plugins()
]

def plugins, do: @plugins
```

Событие — обычная сущность фасада: `InCodec.dump(event)` отдаёт конверт целиком,
`InCodec.load(<Aggregate>.Event, wire)` восстанавливает его по тегу внутри конверта.

## Кодек: по полям или ручной

Контракт объявления по полям — `deps/core/docs/rules/11-domain.md`, «Плагин по полям»,
«Варианты семейства (`Core.Union`)» и «Нагрузка по полям (`Core.Es.Event.Payload`)»;
почему так — `deps/core/docs/adr/0056-codec-plugin-by-fields.md`,
`deps/core/docs/adr/0057-union-variants-by-address.md`,
`deps/core/docs/adr/0058-union-field-open-head.md`,
`deps/core/docs/adr/0059-derived-redump-spec.md`, `deps/core/docs/adr/0097-field-constructor.md`.

- Доменный struct — команда, состояние агрегата, вложенная сущность, вариант семейства — MUST
  объявляться `Core.Struct`; ручной `defstruct` остаётся у Ecto-схем, `Core.View` и ресурсов
  (дескриптор, рабочий каталог). Поле, которого язык спеки не выражает (открытый атом, `term()`,
  `struct()` любого модуля, тегированный union, `Path.t()`), — `typespec:`, а не ручной struct:
  тип с таким полем MUST NOT регистрироваться в `types:` / `union:` Codec-плагина и MUST NOT
  быть целью `entity:` — `CompileError` при сборке (`deps/core/docs/rules/11-domain.md`,
  «Структура по полям»).
- Межполевой инвариант, который должен выполняться и при загрузке, MUST объявляться `validate:`
  у типа, а не ручным плагином: проверку исполняет `Core.Struct.validate/1`, её зовут фабрика
  типа и декларативная загрузка (`deps/core/docs/rules/11-domain.md`, «Структура по полям»,
  «Плагин по полям»).

```elixir
# плохо — ручной struct, а инвариант продублирован в фабрике и в ручном плагине ради загрузки
defmodule Order.Period do
  defstruct [:from, :to]
end

# хорошо — тип по полям, поле вне языка спеки — typespec:, инвариант — validate: у типа
defmodule Order.Period do
  use Core.Struct,
    fields: [
      from: [type: :integer],
      to: [type: :integer],
      label: [typespec: term(), optional: true]
    ],
    validate: true

  def validate(%__MODULE__{from: from, to: to}) when from <= to, do: :ok

  def validate(%__MODULE__{from: from, to: to}),
    do: {:error, Order.Errors.domain(__MODULE__, :inverted, %{from: from, to: to})}
end
```

- Тип, чья wire-форма совпадает с полями один к одному (с точностью до переименования ключа
  `wire:`), SHOULD объявляться по полям: поля — в декларации типа (`use Core.Struct`,
  `use Core.Es.Event.Payload`), плагин регистрирует тип в `types:` и выводит `dump` / `load` из
  его `__core_fields__/0`.
- Семейство union, чей вариант узнаётся по адресу в данных (тег тегированной формы, тег и
  дискриминатор, дискриминатор без обёртки), SHOULD объявляться `use Core.Union, variants:`:
  разбор тега, выбор варианта, `type/1` / `types/0` и ошибки разбора пишет библиотека. Вариант, чьи
  поля расходятся с wire, — ручной `{Type, адрес}` с колбэками `dump_variant/2` / `load_variant/3`,
  а не ручной плагин целиком.
- Поле, которое хранит вариант семейства, SHOULD объявляться видом `union: Family` в декларации
  типа, а не ручной обёрткой над `codec.dump/1` / `codec.load(Family, raw)`: такая обёртка —
  единственное, что держит тип с остальными полями один к одному ручным. Повреждённую форму и
  адрес вне семейства отвечает загрузка семейства (`:invalid_value` / `:unknown_tag`), свой код
  ошибки обёртки уходит.
- `load(Variant, wire)` MUST принимать ту же форму, что отдаёт `dump(variant)`: адрес семейства
  (у тегированной формы — `"type"` и `"content"`, у формы без обёртки — дискриминатор рядом с
  полями), а не поля без адреса, — `load(T, dump(x)) == {:ok, x}` и для варианта. Сгенерированная
  загрузка так и устроена; ручной плагин с асимметричным `load(Variant, поля)` переводится на
  `Core.Union`.
- Ручной плагин — для расхождения сильнее переименования ключа: словарь, вычисляемое или сжатое
  поле.
- Нагрузка события — структура доменного типа со своим плагином — SHOULD объявляться самим типом
  (`payload: Address`), а не повтором его полей спекой `Core.Es.Event.Payload`: кодек события
  передаёт её фасаду без клауз. Нестандартная wire-форма нагрузки — ручной плагин её типа в
  `<Aggregate>.Codec`; клаузы `dump_payload/2` / `load_payload/3` в кодеке событий — `CompileError`
  (`deps/core/docs/rules/11-domain.md`, «Нагрузка-сущность»).
- Спеку пере-дампа jsonb (`Core.Codec.Redump`) декларативного типа и семейства выводит плагин:
  ручная спека такого типа MUST NOT — View ссылается на тип `jsonb: Type`. Ручной
  плагин объявляет спеку колбэком `redump_spec/1`, а не функцией `<форма>_redump_spec/0`; на спеку
  типа другого плагина ручная спека ссылается узлом `{:codec, Type}`, а не вызовом его функции
  (`deps/core/docs/rules/13-repos.md`, «jsonb-нагрузка на read-пути»).

```elixir
# плохо — ручные клаузы повторяют поля один к одному
def dump(%Order.Item{id: id, name: name}, codec), do: %{"id" => codec.dump(id), "name" => codec.dump(name)}

def load(Order.Item, wire, codec) do
  with {:ok, id} <- codec.load(Order.Item.ID, field(wire, :id)),
       {:ok, name} <- codec.load(Order.Item.Name, field(wire, :name)),
       do: {:ok, %Order.Item{id: id, name: name}}
end

# хорошо — декларация полей у типа, плагин регистрирует тип
defmodule Order.Item do
  use Core.Struct,
    fields: [id: [prim: Order.Item.ID], name: [prim: Order.Item.Name]]
end

defmodule Order.Codec do
  use Core.Codec.Plugin,
    types: [Order.Item]
end

# плохо — разбор тега и выбор варианта руками
def load(Order.Discount, wire, codec) when is_map(wire) do
  case field(wire, :type) do
    "fixed" -> load_fixed(field(wire, :content), codec)
    "percent" -> load_percent(field(wire, :content), codec)
    tag -> {:error, Order.Errors.domain(__MODULE__, :unknown_discount, tag)}
  end
end

# хорошо — семейство объявляет варианты в своём модуле
defmodule Order.Discount do
  use Core.Union,
    variants: [
      {Order.Discount.Fixed, "fixed"},
      {Order.Discount.Percent, "percent"}
    ]
end

use Core.Codec.Plugin,
  union: Order.Discount

# плохо — поле с вариантом семейства держит тип ручным ради обёртки
def dump(%Order.Line{id: id, discount: discount}, codec),
  do: %{"id" => codec.dump(id), "discount" => dump_optional(discount, codec)}

def load(Order.Line, wire, codec) do
  with {:ok, id} <- codec.load(Order.Line.ID, field(wire, :id)),
       {:ok, discount} <- load_optional(Order.Discount, field(wire, :discount), codec),
       do: {:ok, %Order.Line{id: id, discount: discount}}
end

# хорошо — поле видом union: в декларации типа
use Core.Struct,
  fields: [id: [prim: Order.Line.ID], discount: [union: Order.Discount, optional: true]]

# хорошо — нагрузка — структура доменного типа: событие объявляет её тип, кодек клауз не пишет
use Core.Es.Event,
  family: Agg.Event,
  payload: Address
```

```elixir
# плохо — ручная спека повторяет спеку полей, на чужую спеку — вызов функции
def snapshot_redump_spec,
  do: {:map, %{id: {:prim, Order.Line.ID}, discount: Order.Discount.Codec.discount_redump_spec()}}

use Core.View,
  fields: [snapshot: [jsonb: {Order.Line.Codec, :snapshot_redump_spec}]]

# хорошо — спеку выводит плагин из декларации типа, View ссылается на тип
use Core.View,
  fields: [snapshot: [jsonb: Order.Line]]

# хорошо — ручной плагин: колбэк, чужой тип — ссылкой {:codec, _}
@impl true
def redump_spec(Order.Summary), do: {:map, %{total: {:prim, Order.Amount}, lines: {:list, {:codec, Order.Line}}}}
```

Round-trip и golden-фикстуры обязательны и для типов по полям —
`deps/core/docs/rules/19-testing.md`, «Codec: round-trip».

## Агрегаты

Вид агрегата — state-stored или event-sourced — выбирается на агрегат (`13-repos.md`, «Вид
агрегата»); контракты обоих (`Version`, `decide` / `evolve`, черновики событий, `id` / `version`,
команда `use Core.Es.Cmd`) нормирует `deps/core/docs/rules/11-domain.md`, «Aggregates». Общее
для обоих:

- домен MUST NOT писать в БД, брокер или очередь — только менять состояние и отдавать события;
  persist — задача репозитория;
- поля аудита (`created_at`, `created_by`, `updated_at`, `updated_by`, `deleted_at`,
  `deleted_by`) MAY; нормирован только их порядок при сборке struct
  (`deps/core/docs/rules/20-agreements.md`, «Сборка struct»);
- все переходы состояния, инварианты и события агрегата принадлежат агрегату и не зависят от
  актора; акторы разделяются usecases и `Project.Authz` (`10-architecture.md`, «Usecases»).
  Команда/функция перехода называется по доменному переходу, а не по актору; `by` и `at`
  передаёт usecase. Доменное условие, зависящее от лица, проверяется в агрегате по `by` и
  доменным полям (автору); право на операцию — `Project.Authz`. Отдельный агрегат заводится по
  самостоятельному жизненному циклу;
- дочерняя сущность агрегата (`Order.Line`) имеет локальную идентичность и инварианты, меняется
  только через корень; своего репозитория, процесса и read-модели не имеет. В state-stored
  агрегате дочерние строки — отдельные таблицы и `children:` `Core.Repo.Pg.StateStored`
  (`13-repos.md`, «Вид агрегата»); в event-sourced — состояние и события агрегата.

### State-stored

- Мутация — функция агрегата: возвращает `Result.t(%Agg{})` и копит событие в
  `events`; сбрасывает их в хранилище репозиторий, в той же транзакции, что и состояние.
- Удаление — soft-delete парой `deleted_at` / `deleted_by`, если строку нужно пережить.
- Агрегат **без событий** заводится осознанно и MUST иметь записанную причину: производность от
  чужого события, собственный жизненный цикл вложения, объём fan-out.

### Event-sourced

`use Core.Es.Aggregate, event_codec:` — приложение пишет `decide/2` и `evolve/2`, свёртку и
`execute/2` даёт библиотека; их контракт — `deps/core/docs/rules/11-domain.md`, «Event-sourced».

- Автор и момент изменения лежат в `by` / `at` событий: поля аудита в состоянии не нужны, а
  soft-delete к агрегату не применяется — удаление является доменным событием.
- Bang внутри `evolve/2` — `deps/core/docs/rules/20-agreements.md`, «Safe vs bang»: колбэку
  некуда вернуть ошибку.

### Команда

Команда event-sourced агрегата — `<Aggregate>.Cmd.<Name>` (`use Core.Es.Cmd`); её контракт
(`by` и `at` в `@enforce_keys`) — `deps/core/docs/rules/11-domain.md`, «Команда». Раскладка — по
файлу на команду (`13-repos.md`, «Событие и команда»).

Собирает команду usecase: `by` — из `User.Current.get(context)`, `at` — из текущего времени
(`Es.Event.At.now/0` либо момента внешнего источника). Брать автора внутри `decide` из контекста
MUST NOT: домен контекста не знает. Если у команды `validate:`, сборщик зовёт
`Core.Struct.validate/1`: автоматической проверки при исполнении команды нет.

## Доменный сервис

- Доменный сервис — чистое правило или расчёт над несколькими агрегатами или значениями
  контекста, не сводимый к одному значению. Живёт понятием `<bc>/<concept>/` —
  `Project.Domain.<BC>.<Concept>.*` (`10-architecture.md`, «Состав контекста»).
- Правило состояния одного агрегата живёт функцией агрегата или `decide/2`; доменный сервис
  состояние не хранит и не заменяет решение агрегата.
- Функции сервиса принимают доменные значения/состояния и возвращают доменное значение, решение
  или `%Error{}` каталога контекста. Без I/O, `Context`, `Repo`, `ReadRepo`, `DAO`, `Ecto`,
  `Oban`, `Logger`, конфигурации, вызовов usecases и внешних сервисов.
- Имя модуля — по предметному понятию (`Pricing`, `Allocation`, `Moderation`). Сервис — внутренняя
  роль контекста, не публичная; usecase загружает агрегаты, зовёт сервис и решение агрегата либо
  передаёт результат в агрегат, затем сохраняет.

```elixir
defmodule Project.Domain.Orders.Pricing do
  @moduledoc "Чистое правило скидки заказа: доменный сервис контекста."

  alias Core.Result
  alias Project.Domain.Orders.{Discount, Order, Profile}

  @spec discount(Order.t(), Profile.t()) :: Result.t(Discount.t())

  def discount(%Order{} = order, %Profile{} = profile) do
    # только доменные значения; ошибки — каталог контекста
    ...
  end
end
```

## Prim и Enum

- Prim, Enum и доменный struct значения MUST быть вложены во владельца значения **по имени**: в
  агрегат (`<Aggregate>.ID`, `<Aggregate>.Name`), а вне `Domain` — в модуль подсистемы или
  read-модели, которому значение принадлежит.
- Примитивы владельца — Prim, Enum и доменные struct'ы значения, включая вложенные struct'ы вроде
  `Details`, `Number`, `Path`, — MUST объявляться в `<owner>/__prims__.ex`. Файл начинается с
  `alias <Owner>` (полное имя владельца), его модули — верхнеуровневые `defmodule <Owner>.<Prim>`;
  имя модуля в иерархии владельца не меняется, а тип, вложенный в примитив, остаётся вложенным в
  него и своего файла не требует (`10-architecture.md`, «Раскладка»).
- Оборачивать примитивы в `defmodule <Owner>` MUST NOT: файл переопределил бы модуль владельца и
  сломал иерархию. Правило действует для любого владельца примитивов, включая подсистемы и
  read-модели; служебный контейнер строк без примитивов под него не попадает.
- Отдельный файл `<owner>/<prim>.ex` MAY заводиться, только когда значение нужно за пределами
  владельца — другому агрегату, read-модели, web, оглавлению контекста или схеме репозитория
  (persist) — либо вложение даёт цикл компиляции. Имя модуля задаёт вложенность, и файл его не
  меняет.
- Примитивы из `<owner>/__prims__.ex` адресуются через модуль владельца: в модуле владельца —
  `alias __MODULE__` и `<Owner>.<Prim>`; в `__prims__.ex` и вне владельца — `<Owner>.<Prim>` через
  alias владельца или пространства имён. Прямой alias на примитив MUST NOT: короткое имя скрывает
  владельца. Значения без владельца (`<BC>.Values.*`) адресуются листом по общему правилу.
- Значение без владельца — то, которое не вводит ни один агрегат (например, его делят несколько
  агрегатов контекста или оно принадлежит событию/команде), — MUST лежать в `values/` контекста —
  `Project.Domain.<BC>.Values.<Value>` в `<bc>/values/<value>.ex`. Значение, общее нескольким
  контекстам, лежит в контексте, который его вводит, — в каталоге агрегата-владельца или в
  `values/` — и другие контексты видят его как публичную роль этого контекста (`10-architecture.md`,
  «Состав контекста», «Публичность модулей и границы контекстов»).
- Общий модуль примитивов приложения (`Project.Prim`) и контекста (`<BC>.Prim`) MUST NOT: значение,
  оторванное от владельца, теряет инварианты.

```text
# плохо — Status вложен в файл агрегата; ActorID — значение без владельца — в корне контекста
lib/project/domain/orders/order.ex
lib/project/domain/orders/actor_id.ex

# хорошо — примитивы Order в __prims__.ex; ActorID под values/ контекста
lib/project/domain/orders/order/__prims__.ex    # Order.ID, Order.Status, Order.Details
lib/project/domain/orders/values/actor_id.ex    # Project.Domain.Orders.Values.ActorID
```

```elixir
# lib/project/domain/orders/order/__prims__.ex
alias Project.Domain.Orders.Order

defmodule Order.ID do
  use Core.Prim.UUID,
    name: "Идентификатор заказа",
    version: 4
end

defmodule Order.Status do
  use Core.Enum,
    values: [:draft, :paid, :shipped]
end

defmodule Order.Details do
  use Core.Struct,
    fields: [
      number: [prim: Order.Number],
      path: [prim: Order.Path]
    ]
end
```

```elixir
# lib/project/domain/orders/order.ex — модуль владельца
defmodule Project.Domain.Orders.Order do
  alias __MODULE__

  defstruct [:id, :status, :details]

  @type t :: %__MODULE__{
          id: Order.ID.t(),
          status: Order.Status.t(),
          details: Order.Details.t()
        }
end

# хорошо — вне владельца примитив адресуется через alias владельца
defmodule Project.Domain.Orders.Order.Client.Usecases do
  alias Project.Domain.Orders.Order

  @spec status(Order.t()) :: Order.Status.t()

  def status(%Order{status: status}), do: status
end

# плохо — прямой alias на примитив скрывает владельца
alias Project.Domain.Orders.Order.Status

# хорошо — значение без владельца адресуется листом
alias Project.Domain.Orders.Values.ActorID
```

- Чувствительное значение объявляется `sensitive: true` (`12-errors.md`).
- Справочник **внешнего** источника объявляется `Core.Enum` с `codes:` — картой «значение →
  код источника». Карта соответствий рядом с модулем MUST NOT: она разойдётся со словарём.
- Собственный словарь домена объявляется через `values:`: кода у него нет и быть не должно.
- Описание значений enum в `@moduledoc` — `deps/core/docs/rules/11-domain.md`, «Описание
  значений в `@moduledoc`». Проверяется: ратчет описаний enum `use Core.Enum.DocsCase`
  (`19-testing.md`, «Ратчеты»).
- Guard'ы в заголовках — `Core.Guard` через `import` (`is/2`, `is_opt/2`, `is_enum/2`,
  `in_enum/3`), а не россыпь `is_*` (`deps/core/docs/rules/20-agreements.md`).

## Context

App-код собирает контекст **только** через `Project.ContextFactory` — кроме границы аксессора
(ниже):

| Функция | Когда |
|---|---|
| `sc/0` | контекст с инициализированным shadow copy, без пользователя |
| `as_user/1` | контекст с `Sc` и текущим пользователем |
| `with_user/2` | докладка текущего пользователя в уже собранный контекст — плаг аутентификации web |
| `with_session/2` | докладка сеанса инициатора (`Core.Es.Event.Session`) — web-плаг сеанса |
| `anonymous/0` | анонимный вызов |
| `system/0` | фоновая работа от системной учётной записи |
| `empty/0` | без `Sc` и без пользователя |

Текущий пользователь адресуется аксессором (`use Core.Context.Accessor`), а не ключом map.
Аксессор текущего пользователя MUST называться `Current` и жить в `__ctx__.ex` владельца
(`deps/core/docs/rules/11-domain.md`, «Context»); вызов — `User.Current.get(context)`. Место
аксессора MUST быть одним из двух. Если
учётная запись — агрегат приложения, — `Project.Domain.<BC>.<Aggregate>.Current` в
`lib/project/domain/<bc>/<aggregate>/__ctx__.ex`, а не отдельная подсистема: его значение — ID
этого агрегата, и прочие контексты видят его как публичную роль контекста (`10-architecture.md`,
«Направления зависимостей»). Если агрегата учётной записи нет (ID приходит от внешнего
провайдера) — подсистема `Project.Auth`: `Project.Auth.Current` в `lib/project/auth/__ctx__.ex` и
`Project.Auth.User.ID`; контекст без агрегатов MUST NOT (`10-architecture.md`, «Состав контекста»).
Прочие прикладные ключи строятся так же: `<Owner>.<Ключ>` в `<owner>/__ctx__.ex`.
Техническое состояние учётной записи (сессии) лежит там же (`10-architecture.md`,
«Состав контекста»).

Сеанс инициатора — модель приложения: что считать сеансом, решает оно, своего плага у библиотеки
нет. Значение `Core.Es.Event.Session` получают все события запроса
(`deps/core/docs/rules/14-events-outbox.md`, «Операция, сеанс инициатора и основание»). Операцию
и основание фабрика не кладёт: операцию создаёт библиотека на транзакцию, основание — шаг
обработки подписчика.

Фабрика MUST быть подсистемой `Project.ContextFactory` — отдельным namespace вне `Domain`: её
зовут контексты, `ProjectWeb`, вход внешней системы и корень (`10-architecture.md`, «Публичность
модулей и границы контекстов»). Ей нужны владельцы ключей контекста, сейчас только аксессор
текущего пользователя.

Аксессор текущего пользователя MUST NOT зависеть от фабрики — ни прямо, ни через другие модули:
фабрика зависит от него, и цикл замкнулся бы. Контекст для своих воркеров и подписчиков она
собирает сама — `Core.Context.new/0`, `Core.Repo.Sc.init/1` и свой аксессор. Почему фабрика —
подсистема, а не модуль контекста учётной записи, —
`deps/core/docs/adr/0044-context-factory-boundary.md`.

Зависимость аксессора от фабрики держит ревью (`10-architecture.md`, «Публичность модулей и
границы контекстов»).

### Время жизни `Repo.Sc`

Контекст владеет ETS-таблицей эталонов `Core.Repo.Sc`. Она MUST NOT переживать единицу работы:

| Вызывающий | Что делает |
|---|---|
| web-запрос | плаг кладёт контекст, `before_send` зовёт `Sc.delete/1` |
| воркер, подписчик, mix-таска | контекст на единицу работы (задача, сообщение, прогон) |
| долгоживущий процесс с контекстом из `init/1` | `Sc.clear/1` после каждой единицы работы |

Долгоживущий контекст без очистки растёт весь срок жизни процесса и отдаёт write-репозиториям
устаревшие эталоны — то есть немой пропуск `update` вместо записи
(`deps/core/docs/rules/20-agreements.md`, «Load/save агрегата»).

## Подписи

Раздел действует, если приложение отдаёт сведения событий — название и сведения для человека
(`CONTEXT.md` библиотеки, «Подписи»). Механизм `Core.Labels.*` и то, что ломает сборку, —
`deps/core/docs/rules/11-domain.md`, «Подписи».

Приложение, отдающее сведения событий, MUST:

- объявлять название у каждого модуля события (`use Core.Labels.Event` после `use Core.Es.Event`), а
  решения по полям — в самой нагрузке (`use Core.Labels.Fields` после `use Core.Es.Event.Payload`);
  карта «тег → название» или подписи полей в презентере и на клиенте MUST NOT: они расходятся с
  доменом молча, при каждом новом событии и поле;
- писать название без подстановок: одно на событие, переменное живёт в сведениях;
- помечать `:hidden` только служебное — версии, внутренние коды, id собственного потока; поле,
  которое человек различает, получает подпись;
- объявлять вид у каждого Prim-идентификатора, достижимого из сведений, — в нагрузке, вложенном
  struct'е, ключе map'ы, — `use Core.Labels.ID` после `use Core.Prim.UUID`: id без вида роняет
  построение сведений исключением на первом событии с ним; id, которого человеку не называют по
  имени, — `kind: :id`;
- объявлять автора событий учётной записью: Prim из `by:` события — `use Core.Labels.ID,
  kind: :user` с `resolver:` — `<Resolver>` владельца записи («Резолвер подписей»). Событие
  страницы событий с подписями дампит автора ссылкой на учётную запись с именем из словаря ссылок:
  автор без вида или `kind: :id` в словарь не попадает и роняет страницу `ArgumentError` на первом
  событии, а `kind: :ref` выходит не той формой;
- подписывать значения Enum объявлением `use Core.Labels.Values` после `use Core.Enum`; ручные
  `label/1` / `labels/0` MUST NOT: их полноту сборка не проверяет, и новое значение уходит без
  подписи. Строка таблицы `@moduledoc` подписью не служит — она описывает значение читателю кода, а
  подпись называет его человеку.

```elixir
# плохо — подстановка в названии, видимое поле скрыто
use Core.Labels.Event,
  title: "Счёт переименован в «…»"
use Core.Labels.Fields,
  labels: [name: :hidden, source: :hidden]

# хорошо
use Core.Labels.Event,
  title: "Счёт переименован"
use Core.Labels.Fields,
  labels: [name: "Название", source: :hidden]
```

```elixir
# плохо — ручная подпись: новое значение Enum соберётся без неё
def label(:active), do: "Активен"
def label(:closed), do: "Закрыт"

# хорошо
use Core.Labels.Values,
  labels: [active: "Активен", closed: "Закрыт"]
```

### Резолвер подписей

`resolver:` у `Core.Labels.ID` называет `<Resolver>` — обычный модуль контекста-владельца записи с
`@behaviour Core.Labels.Resolver`: `<Aggregate>.Resolver` или `<ReadModel>.Resolver`; при нескольких
резолверах — имя по назначению (`<Aggregate>.<Purpose>.Resolver` /
`<ReadModel>.<Purpose>.Resolver`). `Core.Labels` зовёт `get_names/2` по имени модуля напрямую, без
`Core.Config.repo!/1`, поэтому `resolver:` MUST NOT называть behaviour `ReadRepo` или другой модуль
без `get_names/2`. Решение — ADR-0123.

- Резолвер MAY быть тонким фасадом над `ReadRepo` своего контекста (экспортированным, если его
  читает и другой контекст): получает его через `Core.Config.repo!(ReadRepo)` с литералом модуля и
  делегирует `get_names/2`; допустимо отображение узкого `View` в `Core.Labels.Refs.t()` и правило
  отсутствующих id.
- Резолвер живёт у владельца записи, чтобы звать свой `ReadRepo`; публичной ролью контекста он
  MUST NOT быть, проверку доступа MUST NOT нести (`use Project.Authz`, `check_access`) и точками
  входа MUST NOT вызываться.
- Резолвер MUST вызывать `ReadRepo` одним запросом на пачку `ids` (`get_names/2` или `get_many/2`),
  а не запросом на каждый id: словарь ссылок зовёт его один раз на группу.
- Правило `nil`/отсутствующего id — как у словаря ссылок: у записи без имени — `nil`; незаведённая
  собственная запись контекста — отказ `{:error, _}`; запись из внешней системы MAY отдать `nil` до
  загрузки (`deps/core/docs/rules/11-domain.md`, «Словарь ссылок»).
- У `get_names/2` нет `wait:`: дождаться проекции до чтения резолвер не может, а свежесть и кеш
  определяются контрактом `ReadRepo` и самого резолвера.

```elixir
# плохо — `resolver:` называет behaviour `ReadRepo`; резолвер проверяет доступ и читает каждый
# id отдельным запросом
use Core.Labels.ID,
  kind: :ref,
  entity: :<entity>,
  resolver: Project.Domain.<BC>.<ReadModel>.ReadRepo

defmodule Project.Domain.<BC>.<ReadModel>.Resolver do
  @behaviour Core.Labels.Resolver

  use Project.Authz,
    user_type: :client,
    ns: :<bc>

  alias Core.Context
  alias Project.Domain.<BC>.<ReadModel>.ReadRepo

  require Core.Config

  @read_repo Core.Config.repo!(ReadRepo)

  # ...
  @impl true
  def get_names(ids, %Context{} = context) do
    with :ok <- check_access(~w(read)a, context) do
      Core.Result.traverse(ids, &@read_repo.get(&1, :current, context))
    end
  end
end

# хорошо — тонкий фасад: один вызов `ReadRepo` на пачку, без проверки доступа
defmodule Project.Domain.<BC>.<ReadModel>.Resolver do
  @behaviour Core.Labels.Resolver

  alias Core.Context
  alias Project.Domain.<BC>.<ReadModel>.ReadRepo
  require Core.Config

  @read_repo Core.Config.repo!(ReadRepo)

  @impl true
  def get_names(ids, %Context{} = context), do: @read_repo.get_names(ids, context)
end
```

## Связанные правила

- Роли внутри контекста и usecases — `10-architecture.md`
- Ошибки и чувствительные данные — `12-errors.md`
- Persist агрегатов, View и Specs — `13-repos.md`
- События и совместимость wire-формата — `14-events-outbox.md`
- Презентеры и внешний профиль — `15-web-api.md`
- Тесты кодеков и справочников — `19-testing.md`
