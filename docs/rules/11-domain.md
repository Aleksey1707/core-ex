# Домен

- **Область.** `lib/core/prim/**`, `lib/core/enum.ex`, `lib/core/validator/**`, `lib/core/codec/**`,
  `lib/core/struct.ex`, `lib/core/view.ex`, `lib/core/context*`, `lib/core/result.ex`,
  `lib/core/option.ex`, `lib/core/es/**`, `lib/core/labels/**`; у потребителя — агрегаты, профили
  Codec и entity-фасады.
- **Читать перед.** Новым Prim, Enum, кодеком, событием, командой, View или доменным struct;
  правкой агрегата, профиля Codec, `Core.View`, подписей событий; выбором между агрегатом и
  представлением.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

Строительные блоки:

- примитивы и множества — `core/prim`, `core/enum`, `core/validator`;
- сериализация — `core/codec` (+ `core/codec/redump`), профили
  `Project.Codec.Prim.{Internal,External}` и entity-фасады `Project.Codec.{Internal,External}`;
- модели и контекст вызова — `core/view`, `core/context`, `core/es`;
- сквозные типы — `Version`, `Pagination`, `Result` / `Option`.

## Сырое и доменное значение

Сырое значение — то, что приходит извне домена: HTTP-запрос, сообщение брокера, строка БД,
файл, ответ внешней системы. Доменным значением оно не является, пока его не собрал конструктор
доменного типа: `Prim.new/1` (на read-пути — загрузка `Codec`). Отказ конструктора — доменная
ошибка `%Error{kind: :domain}`.

Внешний ввод недоверенный: до конструктора это неограниченный по размеру терм, а не атом,
модуль или готовое доменное значение. Разбор MUST идти на границе слоя — `Params`,
`ProjectIngest`, загрузка `Codec`; в usecase и агрегат уходят только доменные значения.
Отсюда — ограничение размера до разбора, атомы только из существующих, точные коды `Enum`,
запрет `Core.Options` на внешнем вводе. Решение — ADR-0128.

## Prim (доменный примитив)

`Core.Prim` — макрос доменного примитива: `%Mod{value:}`, `new/1`, `new!/1`, `value/1`, `name/0`,
`__domain_kind__/0`, `__domain_type_opts__/0`, `__domain_sensitive__/0`, `__domain_personal__/0`;
на модуле — `prim?/1`, `composed?/1`, `unwrap/1`.

```elixir
use Core.Prim,
  cast: ...,
  name: ...,
  kind: ...,
  mutate: ...,
  validate: ...,
  custom_mutate: ...,
  custom_validate: ...,
  type_opts: ...,
  pipeline_opts: ...,
  sensitive: ...,
  personal: ...
```

`cast:`, `name:` и `kind:` обязательны (без любой из них — `CompileError`), ключ вне списка — тоже
`CompileError`. Конвейер: `cast → mutate → custom_mutate → validate → custom_validate`.

`type_opts:` — опции **типа** (`precision`, `tz`, границы): их отдаёт
`__domain_type_opts__/0` и получают validate-шаги. `pipeline_opts:` (default —
`type_opts`) получают cast/mutate-шаги: опциям обработки (`trim`, `sec_max_len`)
в контракте типа места нет, а шагам они нужны.

Формы шагов у mutate и validate одни и те же — `{Module, opts}`, `fun/1`, `fun/2`
или список любой из них; `cast:` — `fun/1` либо `fun/2`. Контракт модульной формы:
`Core.Mutator` (`@callback mutate/2`) и `Core.Validator` (`@callback validate/2`) —
зеркальные behaviour, мутатор меняет значение, валидатор только проверяет его.

`sensitive: true` и `personal: true` (оба default `false`, флаги независимы) — значение Prim не
попадает ни в `inspect/1`, ни в `Error.detail`; `sensitive: true` вдобавок закрывает ему read-путь
(`Core.View`, Redump), `personal: true` — нет. Какие значения MUST помечаться и чек-лист секрета —
`12-errors.md`, «Чувствительные данные»; ПДн — `23-personal-data.md`, «Разметка».

Опции есть у всех обёрток (`Prim.String` / `Integer` / `UUID` / `Decimal` / `Date` / `DateTime` /
`Compose`). `Prim.Compose` наследует каждую от базового Prim, явный `true` перебивает
наследование, а понижение (`sensitive: false` поверх чувствительной базы, `personal: false` поверх
персональной) — `CompileError`: композит строит внешнюю ошибку сам, и без флага raw ушёл бы в её
`detail` целым.

| Функция | Возврат |
|---|---|
| `new/1` | `Result.t(t())` |
| `new!/1` | `t()`; при ошибке — `raise Exc, error` |
| `value/1` | внутреннее значение |
| `__domain_kind__/0` | атом kind для Codec |
| `__domain_type_opts__/0` | опции типа (`precision`, `tz`, границы) — их читает `Codec.coerce/2` на read-пути |
| `__domain_sensitive__/0` | Prim объявлен `sensitive: true` (наследуется `Prim.Compose`) |
| `__domain_personal__/0` | Prim объявлен `personal: true` (наследуется `Prim.Compose`) |
| `name/0` | имя Prim из `name:` — уходит в message доменной ошибки |
| `Prim.prim?/1` | модуль объявлен через `use Prim` (`__domain_kind__/0` + `value/1`); при необходимости загружает модуль |
| `Prim.composed?/1` | Prim объявлен через `Prim.Compose` (есть `__domain_base__/0`) |
| `Prim.chain/1` | цепочка `Prim.Compose` от модуля до leaf-примитива: `[Mod, Base, …, Leaf]`; `[]` — не Prim |
| `Prim.leaf/1` | leaf-примитив Prim (у не-композита — сам модуль); не Prim — `MatchError` |
| `Prim.unwrap/1` | рекурсивно достать самое внутреннее не-Prim значение |

В function heads: обязательный Prim — `%Mod{}` (default); композиция в `when` — `Core.Guard.is/2` /
`is_opt/2` (`import`, не guards на самом Prim).

Ошибки валидации: `{:error, {code, detail}}` →
`Error.domain(module, code: code, ns: :prim, message: "#{name}: #{detail}", detail: raw)` (в
`Error.detail` — исходный raw; `detail` в кортеже — текст валидации).

### Типизированные обёртки

`Prim.String` / `Integer` / `Decimal` / `UUID` / `DateTime` / `Date` / `Compose` +
`Core.Validator.*` (sibling, не под Prim).

Пролог у всех обёрток один — `Core.Prim.Opts.prepare!/3` при раскрытии `use` (набор ключей →
опции-литералы → `kind:` → значения собственных опций-литералов); метаданные билдера объявляет
`use Core.Prim.Wrapper`. Опции-выражения (`name:`, `mutate:`, `validate:` и свои, перечисленные в
`@moduledoc` обёртки) проверяются в теле модуля (`20-agreements.md`, «Опции `use`»).

Общие ключи обёрток (`name:` — обязательный; `kind:`, `mutate:`, `validate:`, `sensitive:`,
`personal:`) и их передача в базу — у `Core.Prim.Wrapper`: обёртка объявляет в
`use Core.Prim.Wrapper` только свои ключи, а опции базового Prim собирает
`Core.Prim.Wrapper.base_opts/2` (`mutate:` / `validate:` обёртки → `custom_mutate:` /
`custom_validate:` базы). `name:`, `sensitive:`, `personal:` проверяет базовый `use Core.Prim`
(метка `Prim:`), у `Prim.Compose` флаги — она сама. Базовый `use Core.Prim` с неизвестным ключом —
`CompileError`.

**Значения** опций обёрток проверяются на компиляции (`Core.Prim.Opts`, `CompileError`):
границы и их порядок, `%Regex{}`, `%Date{}` / `%DateTime{}`, IANA-зона `tz:`, версия UUID,
`namespace:` / `scope:` UUID, boolean-опции. Проверять их в рантайме нельзя: там ошибка
конфигурации приходит доменной ошибкой первого `new/1` и неотличима от невалидного ввода
пользователя.

Сырой строковый ввод («Сырое и доменное значение») MUST быть ограничен по байтам **до разбора**:
разбор (`String.valid?/1`, `Integer.parse/1`, `Decimal.new/1`) обходит ввод целиком, а `min:` /
`max:` / `min_len:` проверяются уже после него и от стоимости разбора не защищают. У
`Prim.Integer` на ~2 млн цифр разбор к тому же поднимает `SystemLimitError` мимо контракта
`new/1`.

| Обёртка | `sec_max_len` по умолчанию | Без границ |
|---|---|---|
| `Prim.String` | `max_len * 4 + 50` | `CompileError` — примитив без границы принимает ввод любого размера |
| `Prim.Integer` | десятичная запись `max:` + 4 | 40 байт |
| `Prim.Decimal` | запись `max:` + `scale:` + 8 | 64 байта |

Явный `sec_max_len:`, в который не влезает собственный `max:`, — `CompileError`.
Ввод, уже разобранный вызывающим (`integer()`, `%Decimal{}`), границей не ограничен.

Точная длина строки и точное значение числа — явные опции: `len:` у `Prim.String` (целое ≥ 1) и
`exact:` у `Prim.Integer` / `Prim.Decimal`; обе — опции-выражения (ADR-0100). На компиляции они
раскрываются в `min_len == max_len` / `min == max` в `__domain_type_opts__/0` и не сочетаются
с явными границами. Вырожденные границы, заданные парой, — `CompileError` с подсказкой
`len:` / `exact:`; `len:` требует целое ≥ 1, `exact: 0` разрешён.

Проверяется: `test/core/prim/string_test.exs`, `test/core/prim/integer_test.exs`,
`test/core/prim/decimal_test.exs`.

`Prim.UUID` дополнительно: `new/0` (генерация в версии `version:` — 1 / 4 / 7, default 4; у
версии 5 и `:external` `new/0` нет), `format/2` (`:full` / `:hex` / `:urn` — для логов и ключей,
wire-форму задаёт профиль кодека); `check_version: false` снимает проверку версии на разборе,
генерацию не трогает. `version: 7`: `new/0` монотонен в пределах ноды — каждый следующий вызов
`new/0` возвращает большее значение, в том числе внутри одной миллисекунды и после отката
системных часов.

`Prim.UUID` с `version: 5` — идентификатор из ключа (ADR-0017): конструктор — приватный
`from_key/1` от строки или непустого списка строк, его зовёт `from_<key>` модуля.
`namespace:` (UUID-строка) и `scope:` (область ключа, непустая строка) при `version: 5`
обязательны, при других версиях — `CompileError`; `check_version: false` допустим. Нормы
приложения — `deps/core/docs/rules/app/13-repos.md`, «Уникальность без индекса состояния».

`Prim.UUID` с `version: :external` — внешний идентификатор (ADR-0036): UUID источника как есть.
Ни `new/0`, ни `from_key/1` нет — id не выпускается в обход источника, и вызов `new/0` ловится на
сборке; разбор принимает UUID любой версии. `check_version:`, `namespace:` и `scope:` при нём —
`CompileError`. Когда так задаётся id потока — `deps/core/docs/rules/app/13-repos.md`,
«Уникальность без индекса состояния».

`:external` описывает происхождение значения, а не роль: им MAY объявляться и ссылка агрегата на
объект источника, которая id потока не является. Тест выпускает такой id «как источник» —
`Ecto.UUID.generate() |> Agg.ID.new!()` в фикстуре; функции генерации в самом Prim MUST NOT.

Проверяется: `test/core/prim/uuid_test.exs`, describe «идентификатор из ключа (version: 5)» и
«внешний идентификатор (version: :external)».

`Prim.DateTime` дополнительно: `now/0` / `now!/0` (доменное время — «Доменное время
(`Core.Clock`)»), `from/1` / `from!/1` — конверсия **из другого
datetime-Prim** (явный API; `new/1` принимает только raw `%DateTime{}` / ISO8601, не другой Prim).

`Prim.Date` — дата без времени: `today/0` / `today!/0` (в `tz:` модуля или `Core.Config.tz/0`),
`from/1` / `from!/1` — конверсия **из другого date- или datetime-Prim** (datetime приводится к дате
в том же tz). `new/1` принимает только raw `%Date{}` / ISO8601 — ни `%DateTime{}`, ни другой Prim.
Опции: `after:` / `before:` (`%Date{}`), `tz:`; `precision:` нет.

`Prim.Compose` — обёртка над другим Prim (`of:`): `%Mod{value: %Base{}}`. Kind по умолчанию
`:composite` (`Prim.reserved_kinds/0`). Дополнительно: `__domain_base__/0`, `raw/1` (через
`Prim.unwrap/1`). `new/1` принимает raw базы, `%Base{}` или `%Mod{}` (идемпотентно). Вложенная
композиция допустима (`of:` может быть Compose).

Native kinds: `:string`, `:integer`, `:decimal`, `:uuid`, `:datetime`, `:date`
(`Prim.native_kinds/0`). Reserved: native + `:composite`. Опциональный `kind:` — свой атом (не чужой
reserved; проверка `Prim.validate_kind!/3`); тогда в профилях Codec нужны `dump(%Mod{})` и/или
`dump_kind(prim, kind)`.

Правило `name:`: брать из первой строки `@moduledoc` через `Helper.String.first_line/1`.
Импорт `import Core.Helper.String, only: [first_line: 1]` пишет сам модуль: ни `use Core.Prim`
с обёртками, ни `use Core.Enum` его не делают.

Prim вложен в агрегат-владелец **по имени** (`<Aggregate>.Name`); где лежат его файл и значение
без владельца — `deps/core/docs/rules/app/11-domain.md`, «Prim и Enum». В файле агрегата:

```elixir
defmodule Project.Domain.<BC>.<Aggregate> do
  import Core.Helper.String, only: [first_line: 1]

  defmodule Name do
    @moduledoc """
    Название сущности
    """

    use Core.Prim.String,
      name: first_line(@moduledoc),
      min_len: 5,
      max_len: 50
  end
end
```

### Доменное время (`Core.Clock`)

«Сейчас» значений даты и времени — доменное время (`CONTEXT.md`, «Доменное время»): `now/0` /
`now!/0` у `use Core.Prim.DateTime` и `today/0` / `today!/0` у `use Core.Prim.Date` берут момент у
`Core.Clock.now/0` и приводят его к поясу и точности Prim. Реализацию выбирает
`config :core, clock:` на каждый вызов: по умолчанию `Core.Clock.System`, в тестах —
`Core.Clock.Test` (`19-testing.md`, «Время»). Решение — ADR-0083.

- Код, которому нужно доменное «сейчас» без Prim, MUST звать `Core.Clock.now/0`, а не
  `DateTime.utc_now/0`: системные часы тест не остановит.
- Инфраструктура библиотеки — время записей outbox, аренды, поллер, cleaner, хранилище ключей
  субъектов, читатель проекции, метрики — MUST брать реальное время явно: `DateTime.utc_now/0`,
  Prim outbox — через `new/1`, а не `now/0`. Остановленное время ломало бы аренды, уборку и
  чекпоинты.
- Время события уничтожения ключа субъекта — доменное: событие читает домен.

Проверяется: `test/core/clock_test.exs`; реальное время outbox — `test/core/outbox/record_test.exs`,
`test/core/es/outbox_test.exs`, `test/core/outbox/poller_test.exs`.

## Enum (закрытое множество атомов)

`Core.Enum` — макрос enum: значение — **голый атом** (не `%Mod{value:}`), SSOT для Dialyzer
(`@type t`) и runtime.

```elixir
defmodule Status do
  @moduledoc """
  Статус черновика

  | Значение | Описание |
  |---|---|
  | `:new` | создан, на согласование не отправлен |
  | `:in_approving` | отправлен на согласование, решения ещё нет |
  | `:approved` | согласован |
  | `:rejected` | отклонён согласующим |
  | `:failed` | согласование сорвалось по технической причине |
  | `:done` | работа по черновику завершена |
  """

  import Core.Helper.String, only: [first_line: 1]

  use Core.Enum,
    name: first_line(@moduledoc),
    values: ~w(new in_approving approved rejected failed done)a
end
```

Обязателен `name:` и ровно один источник значений: `values:` либо `codes:`
(см. «Внешние коды»). Задать оба — `CompileError`.

| Функция | Возврат |
|---|---|
| `values/0` | список атомов |
| `member?/1` | `boolean()` |
| `cast/1` | `Result.t(t())` (`ns: :enum`, `:invalid_value`) |
| `cast!/1` | `t()`; при ошибке — `raise Exc` |
| `cast_optional/1` | как `cast/1`; `nil` → `{:ok, nil}` |
| `cast_optional!/1` | как `cast_optional/1`; при ошибке — `raise Exc` |
| `dump/1` | wire-строка (`Atom.to_string/1`); `nil` → `nil` |
| `name/0` | строка для message |

### Описание значений в `@moduledoc`

Каждое значение MUST быть описано строкой таблицы в `@moduledoc` своего модуля.
Имя атома — это ярлык, а не объяснение: `:failed` не говорит, чем отличается от
`:rejected`, а `:railcar` — чем от `:truck`. Читателю, который видит enum впервые,
разбираться неоткуда: закрытое множество на то и закрытое, что смысл значений
задан только договорённостью.

- формат — `| Значение | Описание |`; у enum с `codes:` добавляется колонка `Код`;
- первая ячейка строки — значение в форме `inspect/1` в обратных кавычках (`` `:in_work` ``):
  по ней проверка сопоставляет строку со значением, и ячейка `| in_work |` не описывает ничего;
- описание — строчными, без точки в конце, одна строка на значение;
- значение, выведенное из обращения внешним источником, MUST быть помечено
  («выведен из обращения в 2015 году») — иначе читатель примет его за действующее;
- первая строка `@moduledoc` остаётся именем enum: из неё `first_line/1` берёт
  `name:`, который уходит в тексты доменных ошибок. Таблица идёт **после** неё.

Проверяется: тест-модуль `use Core.Enum.DocsCase` (`19-testing.md`, «Enum: описания и внешние
коды»); в библиотеке — `test/core/enum_docs_test.exs`, а строку у каждого значения ещё и
`make credo` (`CredoChecks.EnumValuesTable`, `scripts/credo_checks.exs`) над `lib/`,
`test/support/` и `fixtures/consumer/lib/`.

### Внешние коды (`codes:`)

Если значения нумерует или именует внешний источник, маппинг задаётся опцией `codes:` —
картой `%{atom => code}`, а не отдельной функцией рядом с модулем.

```elixir
# целочисленные коды
use Core.Enum,
  name: first_line(@moduledoc),
  codes: %{human: 1, car: 2}

# строковые коды справочника внешнего источника
use Core.Enum,
  name: first_line(@moduledoc),
  codes: %{human: "HUMAN", car: "CAR"}
```

`values:` при этом **не задаётся**: карта уже перечисляет все значения, и второй
список тех же атомов пришлось бы держать в синхронности с ней. `values/0` выводится
из ключей и упорядочивается **по коду** — так список читается рядом с выгрузкой
источника, а порядок не зависит от внутреннего устройства map.

Добавляет `@type code`, `codes/0` (карта `значение => код`), `to_code/1`, `from_code/1`
(`Result.t(t())`) и `from_code!/1`.

| Тип кодов | `from_code/1` принимает | Не принимает |
|---|---|---|
| целые | целое и его строковую запись (`20` и `"20"`) | `:atom`, `1.0` и прочее не число и не строка → `FunctionClauseError`; неизвестное число и нечисловая строка → доменная ошибка |
| строки | строку, совпадающую **точно** | целое и прочее не строка → `FunctionClauseError`; неизвестная строка → доменная ошибка |

Коды в карте MUST быть одного типа: смешанная карта делает `from_code/1` неоднозначным
(`"5"` пришлось бы искать и как строку, и как число) — `CompileError`. По той же причине
у строковых кодов нет приведения из числа и нормализации регистра: `"WEIGHT"` и `"weight"` —
разные коды, а строковый код `"5"` не то же самое, что целочисленный `5`. Нормализация
сырого значения — задача границы, а не enum («Сырое и доменное значение»).

Карта не должна содержать повторов кодов и пустых строк — иначе `CompileError`.
Пропуски в нумерации источника (изъятые из обращения значения) воспроизводятся
как есть: `from_code/1` на них отдаёт доменную ошибку.

Коды MUST сверяться с выгрузкой источника, а не выписываться по памяти, и MUST быть
покрыты round-trip-тестом по всем `values/0` (`19-testing.md`).

В function heads для enum использовать `Core.Guard` (через `import`):

```elixir
import Core.Guard

when is_enum(status, Status)
when in_enum(status, Status, ~w(new failed)a)
```

`is_enum/2` / `in_enum/3` — макросы (compile-time `mod.values()` / проверка subset ⊆ values). Guard
форсирует `Code.ensure_compiled/1` для enum-модуля (чистая сборка). Опечатка или дубль в subset →
`CompileError`.

Значения инлайнятся в guard литералом, а компилятор этой связи не видит: `Code.ensure_compiled/1`
даёт максимум export-ребро, и правка `values:` не пересобрала бы каллер (guard остался бы на старом
множестве). Поэтому `Core.Guard` регистрирует исходник enum-модуля как `@external_resource`
каллера. Следствие для потребителя: enum, используемый в guard, MUST компилироваться на той же
машине, что и каллер (сборка с `+deterministic` теряет `:source` — тогда инкрементальная пересборка
каллера не гарантирована).

Wire: atom или binary (`Atom.to_string/1`). Schema: `Ecto.Enum, values: Status.values()`. Агрегат:
`status: Status.t()`.

## Codec (Prim и Entity)

Модули библиотеки (Core **не** ссылается на домен приложения, приложение ссылается на Core):

| Модуль | Роль |
|---|---|
| `Core.Codec` | билдер Prim-профиля: `dump` / `load` / `load!` |
| `Core.Codec.Plugin` | behaviour entity-плагина (`@callback` + `use`) |
| `Core.Codec.Helper` | хелперы load/dump для потребителей фасада |
| `Core.Codec.Facade` | билдер entity-фасада (`prim:` + `plugins:`) |
| `Core.Es.Event.Codec` | билдер `<Aggregate>.Event.Codec`: `dump` отдаёт конверт, `load` восстанавливает событие по тегу внутри него |
| `Core.View` | генерирует `<Aggregate>.View.Codec` — кодек представления read-пути (dump-only, `loadable: false`) |

Профили, фасады и реестр плагинов приложения, значения опций профилей —
`deps/core/docs/rules/app/11-domain.md`, «Профили Codec» и «Фасады и реестр плагинов».

Опции Prim-профиля (`use Core.Codec`):

| Опция | Обязательна | Значения |
|---|---|---|
| `uuid:` | да | `:full`, `:hex`, `:urn` |
| `datetime:` | да | `:datetime`, `:iso8601` |
| `datetime_tz:` | да | `:keep`, `:app`, строка IANA-зоны |
| `decimal:` | да | `:decimal`, `:string` |
| `date:` | нет, default `:date` | `:date`, `:iso8601` |

Неизвестная или пропущенная обязательная опция, значение вне списка — `CompileError` при
сборке профиля.

Оси datetime: `datetime:` — форма (`:datetime` → `%DateTime{}`, `:iso8601` → строка); `datetime_tz:`
— `:keep`, `:app` (tz приложения из `Core.Config.tz/0`, резолв в рантайме) или IANA binary
(`DateTime.shift_zone!/2` на dump); точность — `precision: :second | :millisecond | :microsecond`
(default `:second`) в `use Prim.DateTime` (как у `DateTime.truncate/2`), не кодек.

`date:` — форма даты без времени (`:date` → `%Date{}`, `:iso8601` → строка). Единственная
**необязательная** опция профиля: профили, объявленные без неё, продолжают работать.

Приоритет Prim dump: `dump(%Mod{})` → `dump_kind(prim, kind)` → builtin. Приоритет Prim load:
`load(mod, raw)` → `load_kind` → builtin → `mod.new/1`. Kind `:composite` (`Prim.Compose`): dump →
`dump(value)` (рекурсия до leaf); load → `load(base, raw)` + `mod.new(inner)`. Wire-формат композита
= формат базового Prim. Профиль влияет только на dump; load формат-агностичен (приведение — `cast`
примитива).

Entity-фасад (`alias Codec.Internal, as: InCodec`):

```elixir
use Core.Codec.Facade,
  prim: Project.Codec.Prim.Internal,
  plugins: [Project.Domain.<BC>.<Aggregate>.Codec]
```

**Весь интерфейс фасада — `dump/1`, `load/2`, `load!/2`.** Единственная ось диспетчеризации —
модуль: `dump/1` выбирает плагин по `__struct__`, `load/2` — по первому аргументу. Функций «на
случай» (raw-путь, теги) у фасада нет — то, что раньше жило в нём частностями View и событий, ушло в
`Core.Codec.Helper` и в сам плагин.

- `dump/1` / `load/2` / `load!/2` — plugin clauses, иначе делегат в `prim`. Фолбэк `dump/1`
  принимает только struct с полем `value` (`is_prim/1`): struct без плагина и без `value`
  (команда, View) — предупреждение при сборке и `FunctionClauseError`, с `value`, но не Prim, —
  `ArgumentError`
- Результат plugin clause сужен по типам плагина: `load(Mod, data)` —
  `{:ok, %Mod{}} | {:error, _}`, `load(<Aggregate>.Event, data)` — объединение событий кодека,
  событие — ещё и по нагрузке; `load!/2` — само значение или `raise Core.Exc`. Опечатка в поле
  загруженного значения и невозможная clause по результату ловятся при сборке
  (`make consumer-check`). Фолбэк `load/2` по атому не сужен: модуль без плагина компилятор
  не ловит, при исполнении — `ArgumentError`
- Полиморфный wire (тег внутри данных) грузится через **модуль-семейство**:
  `InCodec.load(<Aggregate>.Event, data)`. Семейство объявляет плагин опцией `union:`, конкретный
  тип выбирает он же — фасад про теги не знает. Варианты семейства с адресом в данных — «Варианты
  семейства (`Core.Union`)»
- Модули типов и семейств уникальны между плагинами (`CompileError` на компиляции фасада); теги
  уникальны **внутри своего плагина**, а не приложения
- Plugin: `use Core.Codec.Plugin, types: [...]` — типы плагина; `loadable: true|false`;
  `union: Мод` (требует `loadable: true`). Тип с общей декларацией (`__core_fields__/0`:
  структура по полям, нагрузка события, `Es.ValueChanged`) получает `dump/2` / `load/3` из неё
  сам; тип без декларации — ручными клаузами, `dump/2` обязателен всегда, `loadable: true` требует
  ещё `load/3` (`CompileError`). Ручная клауза на декларативный тип, вариант или семейство с
  выведенной загрузкой — `CompileError` «never match»
- Генерируются `__codec_types__/0`, `__codec_union__/0`, `__codec_loadable__/0`,
  `__codec_redump__/1` (спека пере-дампа типа —
  `13-repos.md`, «jsonb-нагрузка на read-пути»; только на типы со спекой, у плагина без них её
  нет), `__codec_redump_missing__/0` (типы без спеки — отказ по ним бросает фасад), протокол фасада
  `__codec_pattern__/1` (паттерн сужения результата `load/2`, по умолчанию `%Type{}`) и
  `__codec_check__/1` (проверка против всех `plugins:` при сборке фасада, по умолчанию `:ok`) —
  обе MAY переопределяться, о видах плагинов фасад не знает. Реестр вариантов — `Core.Union`,
  у плагина его нет
- `loadable: false` — dump-only (как `<Aggregate>.View.Codec`: у read-модели обратного пути нет)
- Хелперы плагина (импорт при `use`): `field/2` — из `Core.Helper.Map` (generic-аксессор map по
  atom-или-string ключу, доступен любому коду); `dump_optional/2` / `dump_many/2` / `dump_raw/3` /
  `load_optional/3` / `load_many/3` — из `Core.Codec.Helper`. У load-хелперов и `dump_raw/3`
  Prim-модуль идёт первым аргументом — как у `codec.load/2`. В Ecto-схемах `field/2` **не**
  импортировать (конфликт с `Ecto.Schema`) — звать `Helper.Map.field/2`
- `Codec.Helper.dump_raw(Prim, raw, codec)` — дамп значения **без** Prim-обёртки (read-модели):
  значение приводится к своему Prim (`Core.Codec.coerce/2` — kind плюс его `__domain_type_opts__/0`:
  tz и precision) и уходит в обычный `codec.dump/1`. Отдельного raw-формата, который мог бы
  разойтись с агрегатным, больше нет — переопределение `dump/1` в профиле действует и здесь,
  включая plain-kind (`:string`, `:integer`): значение такого Prim не приводится, но обёртка
  строится, иначе wire-формы путей разошлись бы. Тотальна по значению: `nil`, неприводимое
  значение и Prim вне `Core.Codec.coercible_kinds/0` (кастомный kind) проходят как есть.
  На неё опираются `Core.View` и `Core.Codec.Redump`
- Enum-поля кодек не сериализует (атомы как есть)
- Wire-ключи дампа плагина SHOULD быть строками: так пишут плагин по полям и конверт события, и
  такую же форму jsonb отдаёт при чтении. Многотиповый плагин с атомарными ключами у ручных типов
  отдаёт фасаду две формы, и вызывающий не знает, по какому ключу читать. Загрузка читает ключ
  через `field/2` — и строковый, и атомарный; запись по ключу — `13-repos.md`, «Schema»
- `<Aggregate>.Codec` MUST предоставлять `dump`/`load` для самого агрегата и его вложенных сущностей
  (если есть). Поле `events` в dump/load агрегата **не** участвует (события — только через
  `<Aggregate>.Event.Codec`). Вызов фасада из канонической `Schema` — `13-repos.md`, «Schema»;
  ручной маппинг в презентере — `deps/core/docs/rules/app/15-web-api.md`, «Presenters». Реестр
  плагинов приложения, включая кодеки `Core.*` (`Core.Outbox.Codec`), —
  `deps/core/docs/rules/app/11-domain.md`, «Фасады и реестр плагинов».

Кастом Prim в профиле: `@impl true def dump(%Agg.ID{})`, optional `dump_kind` / `load_kind` +
`super`. Для plain-kind (`:string`, `:integer`) такое переопределение MUST быть идемпотентным:
на read-пути (`dump_raw/3`) оно ложится на значение, уже прошедшее dump профиля записи, а
нормализовать его нечем — у форматируемых kind эту роль играет `cast` в `Codec.coerce/2`.

### Плагин по полям

Тип, чья wire-форма повторяет поля один к одному, объявляется декларацией полей у своего типа, а
`dump/2` / `load/3` генерирует `use Core.Codec.Plugin, types: [...]` (решения — ADR-0056, ADR-0097,
ADR-0117, ADR-0118):

```elixir
defmodule Item do
  use Core.Struct,
    fields: [
      id: [prim: Item.ID],
      name: [prim: Item.Name, wire: "title"],
      note: [prim: Item.Note, optional: true],
      status: [enum: Item.Status, default: :new],
      tags: [list: [entity: Item.Tag]]
    ]
end

defmodule Item.Codec do
  use Core.Codec.Plugin,
    types: [Item]
end
```

- Декларация полей одна — у типа: `use Core.Struct`, `use Core.Es.Event.Payload`,
  `use Core.Es.ValueChanged`; плагин регистрирует тип в `types:` и читает его `__core_fields__/0`.
  Опций `fields:` и `variants:` у плагина нет — неизвестная опция `CompileError`. Struct
  декларативного типа порождает сам тип; ручной `defstruct` остаётся у типа с ручным плагином
- Поле спеки — ровно один вид:

  | Вид | Значение поля | Дамп | Загрузка | Голова `dump/2` |
  |---|---|---|---|---|
  | `prim: Prim` | Prim-структура; любой Prim, включая композит, кастомный kind и sensitive | `codec.dump/1` | `codec.load(Prim, raw)` | `%Prim{}` |
  | `enum: Enum` | атом `Core.Enum` | как есть | `cast/1`, при `optional:` — `cast_optional/1`; отказ — ошибка загрузки | `is_atom`, `nil` — только при `optional:` |
  | `entity: Mod` | struct, обслуживаемый фасадом | `codec.dump/1` | `codec.load(Mod, raw)` | `%Mod{}` |
  | `union: Family` | вариант семейства (`union:` у его плагина) | `codec.dump/1` — форма адреса варианта | `codec.load(Family, raw)` | `is_struct` |
  | `list: спека` | список значений вида из спеки элемента | поэлементно | поэлементно; не список — `%Error{ns: :codec, code: :invalid_value}` | `is_list` |
  | `set: спека` | `MapSet` значений вида из спеки элемента | поэлементно, список по JSON-кодировке wire элемента, без повторов | поэлементно в `MapSet`, повторы схлопываются; не список — `%Error{ns: :codec, code: :invalid_value}` | `%MapSet{}` |
  | `map: [key: спека, value: спека]` | map, ключ и значение — своих видов | объект `{"<wire ключа>": <wire значения>}` | ключ и значение по своим видам; не объект — `%Error{ns: :codec, code: :invalid_value}` | `%{}`, не struct |
  | `type: скаляр` | скаляр или `:map` — как `type:` у `Core.View` | как есть | как есть | по скаляру |

- `optional: true` — `nil` в обе стороны, отсутствующий ключ даёт `nil`; у `list:` / `set:` /
  `map:` задаётся у самого поля, не у элемента, ключа или значения. `wire: "ключ"` — строка, по
  умолчанию имя поля строкой; загрузка читает ключ через `field/2` — и строковый, и атомарный. Не
  Prim в `prim:`, не `Core.Enum` в `enum:`, не struct в `entity:`, в `union:` — не модуль, struct
  (текст подсказывает `entity:` или `prim:`) или `Core.Enum` (подсказывает `enum:`), неизвестный
  `type:`, `optional:` внутри `list:` / `set:` / `map:`, неизвестный ключ и повтор wire-ключа —
  `CompileError` с именем хоста, типа и поля
- `set:` и `map:` — поле-множество и поле-словарь (`CONTEXT.md`; решение — ADR-0091). Элемент
  множества и значение словаря — любой вид спеки, как элемент `list:`, включая вложенные `set:` /
  `map:`. Wire у вида один: множество — JSON-список, упорядоченный по JSON-кодировке wire элемента
  (`Jason.encode!/1`), а не по обходу `MapSet` и не по терму (`%Date{}` и `%Decimal{}` как термы
  сравниваются по полям struct), — одно значение даёт один wire, в любом профиле и у плагина,
  пере-дампа и View одинаково; элементы с равным wire `dump` схлопывает. Словарь — объект, порядок
  его ключей не гарантируется. Загрузка множества не требует ни порядка, ни отсутствия повторов в
  wire. Ошибка элемента списка и множества — ошибка поля с `detail: %{field: поле, index: индекс в
  wire}`, ошибка ключа или значения словаря — с `detail: %{field: поле, key: wire-ключ}`, причина —
  в `parent`; два wire-ключа, которые после загрузки дали один ключ (Prim ключа нормализует
  значение), — такая же ошибка с ключом в пути, без `parent`, а не молчаливое схлопывание
- Ключ словаря MUST быть видом с wire-строкой: Prim со строковой базой (`Prim.String`, `Prim.UUID`,
  `Prim.Compose` над ними; kind встроенный), `enum:` (wire — строка значения) или `type: :string`.
  Prim со своим `kind:` (`kind: :slug` над `Prim.String`) ключом MUST NOT: его дампит клауза
  `dump_kind/2` профиля, и строка ли wire — при сборке неизвестно.
  Иной ключ, Prim `personal: true` или `sensitive:` ключом (ключ объекта лежит открыто в wire и в
  индексе `jsonb`), `map:` без `key:` / `value:` или с лишним ключом — `CompileError` с именем поля
- `type: :map` — map без спеки ключа и значения: загрузка отдаёт её как есть, в `@type` — `map()`.
  В Codec-плагине по полям поле вида `type: :map` без объявленного `personal:` — непрозрачный
  wire-контейнер: маркер `{"$pd": …}` в нём не разбирается и грузится как есть (так лежит
  `payload` записи outbox); `personal: false` маркер отвергает, `personal: true` делает значение
  ПДн-местом. Словарь, у
  которого вид ключа и значения известен, SHOULD объявляться `map:`, набор без повторов — `set:`, а
  не `list:`: иначе вид теряется в `@type`, в подписях и в проверке загрузки, а семантику множества
  держит каждый вызывающий сам. В нагрузке события `type: :map` требует `personal: true` /
  `personal: false` («Нагрузка по полям»)

  ```elixir
  # плохо — вид ключа и значения потерян, набор ролей допускает повтор
  quotas: [type: :map],
  roles: [list: [prim: Role.ID]]

  # хорошо
  quotas: [map: [key: [prim: Role.ID], value: [type: :non_neg_integer]]],
  roles: [set: [prim: Role.ID]]
  ```

- `default:` — одно типизированное значение поля (`Core.Struct`), оно же значение `defstruct`;
  загрузка подставляет его, если wire-ключа нет, без промежуточного dump/load. Явный `null`
  `default:` не заменяет: у `optional: true` это `nil`, у обязательного поля — ошибка загрузки.
  Так развивается строка jsonb state-stored агрегата: поле, добавленное в тип, читается из строк,
  записанных до него. `default:` есть только в структуре: нагрузка события развивается новым тегом
  и апкастом (`14-events-outbox.md`), `default:` у неё — `CompileError`. Иной fallback для старого
  wire — апкаст или ручной плагин
- Тип с общей декларацией MUST быть собран выше `use Core.Codec.Plugin` (в том числе в том же
  файле): плагин читает его `__core_fields__/0` при раскрытии `use`. Ручной тип без декларации
  требует ручных `dump/2` / `load/3` (и `redump_spec/1` для пере-дампа) — клауза обязательна,
  иначе `CompileError`
- Тип с полем `typespec:` (в любой глубине спеки) MUST NOT регистрироваться в `types:` /
  `union:` и MUST NOT быть целью `entity:`: у поля нет wire, и `dump` / `load` его не выводят —
  `CompileError` с именем поля (у `entity:` — и обоих типов). Спеку пере-дампа такой тип не
  получает; его место — значение домена без wire
- Голова `dump/2` закрывает struct и Prim каждого поля, множество — `%MapSet{}`, словарь — `%{}`:
  значение не того Prim, список вместо множества или словаря — предупреждение при прямом вызове
  плагина, через фасад — `FunctionClauseError` при исполнении
- Поле `union:` голова проверяет только `is_struct` (при `optional:` — и `nil`); тип чтения поля —
  `struct()`, тип записи — объединение `write_t()` вариантов семейства: варианты знает модуль
  семейства, а не плагин родителя (решение и цена — ADR-0058, ADR-0097). Struct другого плагина
  фасада ловит только чтение (`:unknown_tag`) — round-trip поля,
  `19-testing.md`, «Codec: round-trip»
- `load/3` собирает struct литералом, а не через `new`: загрузка восстанавливает записанное, и
  межполевые инварианты конструктора не выполняются. Инвариант, нужный и на загрузке, объявляет
  `validate:` у типа, его исполняет `Core.Struct.validate/1` после всех полей; ручной плагин ради
  этого MUST NOT. Первая ошибка поля — итог, лишние ключи wire игнорируются, результат сужен до
  `{:ok, %Type{}} | {:error, _}`
- Плагин, все типы которого декларативные, ручных `dump/2` / `load/3` не пишет. Многотиповый
  плагин MAY смешивать: декларативные типы и типы с ручными клаузами `dump/2` / `load/3` в том же
  плагине. Сгенерированные клаузы стоят первыми, ручные — одна с ними функция, `@impl true` на
  ручной клаузе допустим. Ручная клауза на декларативный тип, вариант или семейство с выведенной
  загрузкой — `CompileError` «never match» со списком таких клауз: валидное значение до неё не
  доходит, и она молча ловила бы только невалидное; у одного типа один источник wire. Тип задаёт
  литерал в голове (`%Type{}`, у `load/3` — `Type`) или guard переменной первого аргумента
  (`when mod in [...]`)
- `@spec` у `dump/2` / `load/3` плагина с декларативным типом или семейством — `CompileError`:
  спека — контракт всей функции, включая сгенерированные клаузы, и спека ручного типа сузила бы их
  без сигнала сборки, только ошибкой Dialyzer у вызывающего. Контракт задаёт `@callback`
  `Core.Codec.Plugin` (`20-agreements.md`, «Спецификации типов»)
- Тип из `types:` без декларации и без ручной клаузы `dump/2` (при `loadable: true` — и `load/3`) —
  `CompileError`. Клаузой типа считается та, чей первый аргумент — `%Type{}` (у `load/3` — `Type`),
  переменная с guard `var in [...]` — для модулей списка, или не литерал типа вовсе (переменная,
  `%mod{}`)
- `loadable: false` — генерируется только `dump/2`
- Семейство объявляется модулем семейства (`Core.Union`, «Варианты семейства»): плагин получает
  `union: Family` и берёт состав из `__core_variants__/0`. Семейство без реестра (кодек событий)
  требует ручную клаузу `load(Family, wire, codec)` — без неё `CompileError`
- Спеку пере-дампа (`Core.Codec.Redump`) типа плагин выводит из общей декларации —
  `{:map, %{wire-ключ => спека}}` (решение — ADR-0059):

  | Вид поля | В спеке |
  |---|---|
  | `prim:` с приводимым kind, включая plain-kind (`:string`, `:integer`) | `{:prim, P}` |
  | `prim:` с кастомным kind, `enum:`, `type:` | нет |
  | `prim:` sensitive (и элементом `list:` / `set:`, значением `map:`) | `:sensitive` — ключ удаляется на read-пути |
  | `entity: M`, `union: F` | `{:codec, M}` / `{:codec, F}` |
  | `list: спека` | `{:list, спека элемента}`; нет, если у элемента её нет |
  | `set: спека` | `{:set, спека элемента}` — с каноническим порядком; нет, если у элемента её нет |
  | `map: [key:, value:]` | `{:dict, ключ, значение}`, `nil` — часть без спеки; нет, если её нет у обеих |

- Ручной плагин объявляет спеку ручного типа колбэком `redump_spec/1` (optional `@callback`
  `Core.Codec.Plugin`, `@impl true`); тип без клаузы колбэка — `ArgumentError` при первом
  пере-дампе с именами типа и плагина. Клауза `redump_spec/1` на декларативный тип — `CompileError`
  «never match», как ручная клауза `dump/2`

Проверяется: `test/core/codec/plugin_fields_test.exs`, `test/core/codec/plugin_redump_test.exs`;
голова `dump/2` — `make consumer-check`.

### Варианты семейства (`Core.Union`)

Семейство вариантов (термины — `CONTEXT.md`) объявляет состав и адреса в своём модуле, а дамп в
форме адреса, загрузку варианта и семейства и ошибки разбора генерирует Codec-плагин
(решения — ADR-0057, ADR-0097, ADR-0101):

```elixir
defmodule Shape do
  use Core.Union,
    variants: [
      {Shape.Circle, "circle"},
      {Shape.Rect, {"polygon", kind: :rect}},
      {Shape.Triangle, {"polygon", kind: :triangle}},
      {Shape.Blob, "blob"}
    ]
end

use Core.Codec.Plugin,
  union: Shape

@impl true
def dump_variant(%Shape.Blob{} = blob, codec), do: %{"points" => dump_many(blob.points, codec)}

@impl true
def load_variant(Shape.Blob, fields, codec) when is_map(fields) do
  with {:ok, points} <- load_many(Shape.Point, field(fields, :points), codec),
       do: {:ok, %Shape.Blob{points: points}}
end
```

- `variants:` — непустой список `{Type, адрес}`; полей объявление не знает: у декларативной
  структуры (`use Core.Struct`) они берутся из её `__core_fields__/0`, у Prim — это значение Prim, у
  типа с ручным Codec — колбэки `dump_variant/2` / `load_variant/3`. Вариантом MAY быть Prim:
  полиморфный получатель (телефон/email) — одно поле
- Адрес — одна из форм, одна на семейство:

  | Адрес | Wire |
  |---|---|
  | `"tag"` | `%{"type" => "tag", "content" => поля}` — тегированная форма |
  | `{"tag", key: value}` | тегированная форма, `"key" => value` внутри `content` |
  | `[key: value]` | поля и `"key" => value` без обёртки |

- Дискриминатор — одна пара `key: value`, значение атомом или строкой; дамп пишет его как объявлено
  (атом — атомом, как `enum:`), загрузка сравнивает по строке. Поле struct с именем
  дискриминатора в поля варианта не входит: загрузка оставляет его значение по умолчанию, и оно
  MUST равняться `value`
- Вариант-Prim — только тегированная форма: `"content"` — дамп Prim, наложить на него дискриминатор
  нечем. Prim-вариант занимает свой модуль в фасаде, как любой тип плагина: тот же Prim не
  объявляется ещё и полем `prim:` в том же фасаде
- `CompileError` с префиксом `Union: variants:`: две формы адреса в семействе, повтор адреса,
  общий тег у вариантов без дискриминатора у каждого, разные ключи дискриминатора у одного тега (у
  формы без обёртки — во всём семействе), wire-ключ дискриминатора занят полем декларативного
  варианта, значение поля-дискриминатора по умолчанию не равно адресу, вариант не struct,
  вариант-Prim не в тегированной форме
- Ручной вариант пишет только поля — колбэками `dump_variant/2` / `load_variant/3` (optional
  `@callback` `Core.Codec.Plugin`, `@impl true`); адрес, обёртку и выбор варианта пишет плагин.
  Ручной вариант без клаузы колбэка — `CompileError`
- Порождаются `dump/2` варианта в форме адреса, `load(Type, wire, codec)` — сверяет адрес и грузит
  поля, так что `load(Type, dump(x)) == {:ok, x}`, `load(Family, wire, codec)` — на любой term,
  `type/1` (тег; у формы без обёртки — значение дискриминатора строкой) и `types/0`; у модуля
  семейства — `__core_variants__/0`, `types/0` и `variant/1`. Ручная клауза `dump/2` / `load/3` на
  вариант или семейство — `CompileError` «never match», `@spec` у `dump/2` / `load/3` —
  `CompileError`, как у декларативного типа
- Ошибки разбора — `%Error{kind: :domain, ns: :codec}`: у загрузки семейства повреждённая форма
  (не map, нет тега-строки, `content` не map у варианта-структуры, нет дискриминатора) —
  `:invalid_value`; адрес вне семейства или, у `load(Type, …)`, не этого варианта — `:unknown_tag`
  с `detail: %{tag:, discriminator:}`
- Ключи тегированной формы общие с `Core.Codec.Redump` (`{:tagged, _}`); ключ содержимого —
  `content`, прежний `fields` не читается. Адрес — wire-контракт:
  переименование ломает чтение записанного, ловят его golden-фикстуры
- Спека пере-дампа варианта — форма его дампа: тегированный — `{:tagged, %{тег => {:map, поля}}}`,
  без обёртки — `{:map, поля}`; дискриминатор в неё не входит. Семейство с тегированной формой даёт
  `{:tagged, %{тег => {:map, …}}}`, где спеки вариантов одного тега слиты в одну map; форма без
  обёртки — `{:map, слияние спек всех вариантов}`. Одноимённый wire-ключ с разной спекой у сливаемых
  вариантов — `CompileError` с именами плагина, вариантов и ключа: пока нет узла дискриминатора,
  слитые варианты делят спеку ключа (ADR-0059)
- Ручной вариант объявляет спеку **своих полей** (`{:map, _}`) клаузой `redump_spec/1`: обёртку и
  слияние делает плагин, конфликт с ручным вариантом — `ArgumentError` при запросе спеки семейства.
  Ручной вариант без клаузы — `ArgumentError` и у варианта, и у семейства. Клауза `redump_spec/1`
  на декларативный вариант — `CompileError` «never match»; семейство без реестра вариантов
  объявляет спеку клаузой колбэка

### Dump/load только через фасад

Вложенные сущности и соседние типы — **только** через фасад, не через модуль чужого плагина:
фасад знает только зарегистрированные плагины (`deps/core/docs/rules/app/11-domain.md`, «Фасады и
реестр плагинов»).

Внутри плагина — аргумент `codec` (`dump/2`, `load/3`) и хелперы `load_optional/3`,
`load_many/3`. Снаружи плагина — `InCodec` / `OutCodec`.

```elixir
# плохо
Item.Codec.dump(item, codec)
Attachment.Codec.load(Attachment.File, raw, codec)
Item.Codec.dump(item, InCodec)

# хорошо
codec.dump(item)
codec.load(Item, raw)
load_many(Item, list, codec)
InCodec.dump(item)
```

События исключением не являются: `InCodec.dump(event)` отдаёт конверт целиком,
`InCodec.load(<Aggregate>.Event, data)` восстанавливает событие по тегу — модуль событий агрегата
объявлен семейством (`union:`), и конкретный тип кодек выбирает сам; `InCodec.load(Mod, data)` —
когда тип известен. Обёрток на `<Aggregate>.Event` и обходных `load_for_channel`, которые зовут
соседний `*.Codec` в обход фасада, не заводить.

Алиасы профилей — `deps/core/docs/rules/app/20-agreements.md`, «Алиасы приложения»; коллизии
коротких имён — `20-agreements.md`, «Алиасы модулей».

## Структура по полям (`Core.Struct`)

Доменный struct — команда, состояние агрегата, вложенная сущность, вариант семейства — MAY
объявляться структурой по полям (`CONTEXT.md`): `use Core.Struct, fields: [...]` на языке спеки
полей порождает `defstruct`, `@enforce_keys`, `@type t` и `@type write_t` из одной декларации
(решения — ADR-0090, ADR-0097, ADR-0117, ADR-0118). Та же декларация — вход Codec-плагина по
полям и ПДн-плана (`<Aggregate>.Event.Codec`), второй декларации нет. Ручной `defstruct` MAY
остаться: роли проверяют у него только то, что видно без спеки полей. Конструктора у структуры
нет: сборку даёт литерал `%S{}`, защиту записи — `write_t()`. Struct нагрузки события и View
порождают свои builder'ы («Нагрузка по полям»; `13-repos.md`, «View (read-модель)»).

```elixir
defmodule Project.Domain.<BC>.Account.Address do
  use Core.Struct,
    fields: [
      city: [prim: Project.Domain.<BC>.Account.City],
      note: [prim: Project.Domain.<BC>.Account.Note, optional: true, wire: "comment"],
      kind: [enum: Project.Domain.<BC>.Account.AddressKind, default: :postal],
      tags: [list: [prim: Project.Domain.<BC>.Account.Tag], default: []],
      holder: [prim: Project.Domain.<BC>.Account.Holder, optional: true, personal: true]
    ]
end
```

- Виды поля — `prim:` / `enum:` / `entity:` / `union:` / `list:` / `set:` / `map:` / `type:`
  («Плагин по полям») и `typespec:` — поле без wire. Поле хранит значение своего вида:
  Prim — сам Prim, `set:` — `MapSet` (`MapSet.t(<элемент>)` в `@type t`), `map:` — map
  (`%{optional(<ключ>) => <значение>}`)
- `wire: "ключ"` — wire-ключ поля; его пишет Codec-плагин, объявляет структура, и второго
  источника нет. `subject:` — субъект ПДн-места поддерева (`:aggregate_id`, поле нагрузки
  `{:payload, поле}` или имя, соседнее поле `{:local, поле}`); адресацию и проверки разрешает
  нагрузка события — `23-personal-data.md`, «ПДн-место»
- `personal: true` делает значение поля ПДн-местом — оно шифруется целиком, без спуска внутрь;
  ПДн-местом становится и каждое место с Prim `personal: true`, `personal: false` этого не
  отменяет. `set:` и ключ `map:`, где лист ПДн, поднимают границу до контейнера. Разметка ПДн
  заменяет `destroyable:`: отдельного флага нет, `destroyable:` — `CompileError` с текстом, что
  ПДн-место объявляет `personal: true`, а уничтоженное значение в типе появляется само
- Два типа: `t()` — чтение, на каждом ПДн-месте `| Core.Es.Personal.Destroyed.t()` (до `| nil` от
  `optional:`); `write_t()` — запись, без уничтоженного значения; `entity:` в типе записи
  ссылается на `write_t()` сущности, `union:` — на типы записи вариантов, `list:`/`map:` —
  поэлементно и по значению. Без ПДн-мест `@type write_t :: t()`. Где какой — `CONTEXT.md`,
  «Тип чтения», «Тип записи»; `t()` допускает значение после уничтожения ключа
  (`23-personal-data.md`, «Уничтоженное ПДн-значение»)
- `optional: true` значит только «значение может быть `nil`» (`| nil` в `@type t`), а не «ключ
  можно не указывать». Обязательность ключа задаёт только `default:`: ключ обязателен, пока у
  поля нет значения по умолчанию:

  | `optional:` | `default:` | Ключ в `%S{}` | В `@type t` |
  |---|---|---|---|
  | — | — | обязателен | `T` |
  | `true` | — | обязателен | `T \| nil` |
  | — | значение | можно не указывать | `T` |
  | `true` | `nil` или значение | можно не указывать | `T \| nil` |

  Необязательное поле без `default:` — когда каждая сборка `%S{}` решает про него явно: новое поле
  роняет сборку каждого литерала, а не даёт тихий `nil`
- `default:` — одно типизированное значение поля, оно же значение `defstruct`; Codec подставляет
  его при отсутствующем wire-ключе без dump/load. Выражение — литерал, чистая функция Prim
  (`Currency.new!("RUB")`, `MapSet.new([@admin])`) или атрибут модуля выше `use` — вычисляется
  один раз при сборке модуля, и все struct получают одно значение: `now!` / `generate` в
  `default:` — MUST NOT. У `set:` значение по умолчанию — `MapSet` (`MapSet.new()`), у `map:` —
  map (`%{}`): элементы, ключи и значения сверяются с видами спеки. Явный `null` `default:` не
  заменяет: у `optional: true` это `nil`, у обязательного поля — ошибка загрузки
- `typespec: ast` — поле, которого язык спеки не выражает (открытый атом, `term()`, `struct()`
  любого модуля, тегированный union, `Path.t()`): значение опции — AST типа. Он попадает в
  `@type t` и `write_t` как есть, алиасы разрешает компилятор в модуле структуры; `optional: true`
  даёт `| nil`, `default:` — общие правила, а сверка вида принимает любое значение. Соответствие
  значения AST проверяет Dialyzer, а не сборка. `personal:` над полем `typespec:` — в том числе
  над поддеревом, где он встречается, — `CompileError`: у поля без wire нет ПДн-мест. Вид есть
  только у структуры по полям и команды; нагрузка события и `Core.View` его отвергают, а тип с
  таким полем не регистрируется в Codec-плагине по полям («Плагин по полям»)
- `validate: true | :name` — межполевая проверка собранного struct: `true` — функция
  `validate/1`, атом (кроме `false` и `nil`) — функция `name/1`; проверка MAY быть `defp`, её
  наличие проверяет сборка. Исполняет проверку `Core.Struct.validate/1`: тип без проверки и `:ok`
  дают `{:ok, struct}`, `{:error, %Core.Error{}}` (включая `Error.many`) — как есть, другой
  возврат — `ArgumentError`. Загрузка Codec-плагина по полям зовёт проверку после всех полей, и
  ошибка поля побеждает; `dump`, литерал `%S{}` и read-путь её не зовут. Нагрузка события
  `validate:` — `CompileError` («Нагрузка по полям»); у команды проверку зовёт тот, кто собирает
  команду («Команда»)
- `events: Family` — опция `use` уровня модуля, модуль семейства событий (`Core.Es.Event.Family`),
  литерал: порождает поле накопленных событий `events` с типом `Core.Es.Events.t(Family.t())` и
  значением по умолчанию `Es.Events.new()` — ключ в `%S{}` можно не указывать. Поле в спеку не
  входит: плагин по полям его не видит, подписи — тоже (решение о нём не объявляется, подпись на
  нём — `CompileError`). Опция state-stored агрегата («State-stored»); поле `events` в `fields:`
  рядом с `events:` и не семейство — `CompileError`
- `default:` не того вида (список на месте `set:`; у `typespec:` сверка вида принимает любое
  значение), `default: nil` без `optional: true`, `personal:` у поля `typespec:` и значение, в
  котором есть Prim `personal: true` или `sensitive:` (значение ушло бы в исходник и байткод), —
  `CompileError` `Struct: fields: <поле>: …`; остальные отказы, включая `destroyable:`, —
  перечень в `@moduledoc` `Core.Struct`

Что роль проверяет у структуры по полям — в разделе роли:

| Роль | Раздел |
|---|---|
| команда `use Core.Es.Cmd` | «Команда» |
| состояние event-sourced агрегата | «Event-sourced» |
| состояние state-stored агрегата | «State-stored» |
| вложенная сущность, вариант семейства с плагином по полям | «Плагин по полям» |
| подписи `use Core.Labels.Fields` | «Подписи полей (`Core.Labels.Fields`)» |

Состояние state-stored агрегата структурой по полям MAY объявлять `optional:` и `default:` у любого
поля.

```elixir
# плохо — значение по умолчанию вычислено при сборке: у всех struct один и тот же момент
use Core.Struct,
  fields: [created_at: [prim: CreatedAt, default: CreatedAt.now!()]]

# хорошо — момент указывает каждая сборка struct
use Core.Struct,
  fields: [created_at: [prim: CreatedAt]]
```

Проверяется: `test/core/struct_test.exs`; загрузка — `test/core/codec/plugin_fields_test.exs`,
отказы плагина и подписей — `test/core/codec/plugin_test.exs`,
`test/core/labels/fields_test.exs`; роли — тесты своих builder'ов; вывод типов —
`make consumer-check`.

## Aggregates

Агрегат бывает state-stored и event-sourced (термины — `CONTEXT.md`): вид выбирается на агрегат,
оба вида остаются. Оба версионируются через `Version` (optimistic lock).

Слой домена без persist, мутации state-stored агрегата, soft-delete и поля аудита —
`deps/core/docs/rules/app/11-domain.md`, «Агрегаты».

### State-stored

- `version` поднимает домен, репозиторий её только проверяет.
- При мутациях копят uncommitted `events: []` (prepend / append — единообразно в агрегате; flush
  делает `Enum.reverse` при необходимости).
- Состояние MAY объявляться структурой по полям («Структура по полям (`Core.Struct`)») или
  ручным `defstruct`. У структуры по полям поле событий MUST объявляться опцией `events:` с
  семейством кодека событий агрегата, а не полем в `fields:`: репозиторий пишет события из поля
  `events`, а тип поля называет события, которые агрегат копит.

```elixir
# плохо — поле событий видом спеки: тип не называет семейство, репозиторий не собирается
use Core.Struct,
  fields: [
    id: [prim: Role.ID],
    version: [prim: Version],
    events: [list: [union: Role.Event], default: []]
  ]

# хорошо
use Core.Struct,
  fields: [
    id: [prim: Role.ID],
    version: [prim: Version]
  ],
  events: Role.Event
```

Проверяется: `CompileError` в `use Repo.Pg.StateStored` — `entity:` структурой по полям без
`events:` или с семейством не кодека `event_codec:` (`test/core/repo/pg/state_stored_test.exs`);
тип и значение по умолчанию поля `events` — `test/core/struct_test.exs`.

### Event-sourced

`use Core.Es.Aggregate, event_codec:` — автор пишет `decide/2` и `evolve/2`, библиотека
генерирует свёртку `fold/2` / `fold/3` и чистый шаг `execute/2` (исходы — moduledoc
`Core.Es.Aggregate`).

- `id` и `version` состояния ведёт только библиотека: домен MUST NOT ставить их ни в `decide`,
  ни в `evolve`. Начальное состояние — `%Agg{id: id}`, «не создан» — `version: nil`.
- Состояние структурой по полям («Структура по полям (`Core.Struct`)»): у каждого поля, кроме
  `id`, MUST быть `optional: true` или `default:` — библиотека собирает начальное состояние мимо
  обязательных ключей, и до события создания поле без `default:` равно `nil`, а поле с `default:`
  (`[type: :boolean, default: false]`) — своему значению по умолчанию. Литерал `%Agg{id: id}` вне
  библиотеки (в тесте) собирается, только если у каждого поля, кроме `id`, есть `default:`
  (например `optional: true, default: nil`), иначе — `struct(Agg, id: id)`. Порядок
  `use Core.Struct` и `use Core.Es.Aggregate` не важен. Поля событий у состояния нет: `events:`
  MUST NOT — события возвращает `decide/2`, а не копит состояние.
- `decide(команда, состояние)` → `{:ok, [черновик]} | {:error, %Core.Error{}}`: `id` события,
  `aggregate_id`, версию, `by` и `at` проставляет библиотека. Команда без изменений —
  `{:ok, []}`. Причина не `%Core.Error{}` — ошибка контракта, а не отказ: единственная точка
  применения решения (`execute/2`, одиночная команда и цепочка) поднимает `ArgumentError` с
  агрегатом и модулем команды.
- Цепочку команд одного агрегата (`CONTEXT.md`, «Цепочка команд») исполняет один
  `Agg.execute(state, commands)` над списком. Своя свёртка через `agg.execute(acc, command)` над
  модулем-переменной — MUST NOT: состояние чужого агрегата сборка у неё не видит (ADR-0087).

  ```elixir
  # плохо — `execute_all(Account, %Order{}, commands)` сборка пропускает
  def execute_all(agg, state, commands), do: Enum.reduce_while(commands, ..., &agg.execute(...))

  # хорошо — голова закрывает состояние агрегата
  @repo.get_decision(id, version, context, &Account.execute(&1, commands))
  ```
- Элемент результата — черновик события (`CONTEXT.md`, «Черновик события»); он MUST строиться
  только самим событием: `Event.Mod.draft(payload)` у события с нагрузкой, `Event.Mod.draft()` —
  без неё. Кортеж `{Event.Mod, payload}`, собранный вручную, библиотека примет, но нагрузку в нём
  сборка не сверяет. Модуль события в переменной (`event.draft(payload)`, `&event.draft(&1)`) —
  MUST NOT: вызов через модуль-переменную сборка не проверяет вовсе. Список черновиков строит
  захват `&Event.Mod.draft/1` — арность он сверяет, нагрузку элементов списка не видит ни одна
  форма.
- `not_found` / `already_exists` — доменные ошибки `decide` по `version: nil`: существование
  агрегата решает домен, а не репозиторий.
- Несколько событий одной команды — `with` и `fold/3`: следующее решение видит состояние после
  предыдущего события.
- `evolve(состояние, событие)` → голое состояние: чистый, без проверки инвариантов и без
  catch-all. Голова `evolve` MUST матчить только событие, не значения состояния: событие — уже
  случившийся факт, и отказаться от него свёртка не вправе. Инвариант, который захотелось
  проверить в `evolve`, принадлежит `decide`.
- Полноту `evolve` проверяет сборка репозитория агрегата (`use Core.Es.Aggregate.Repo`,
  `13-repos.md`, «Write event-sourced агрегата»): у агрегата без репозитория clause, пропущенная
  для события кодека, найдётся только при свёртке.
- Удалённый тип события (тег остаётся в `tags:`) — клауза `evolve`, возвращающая состояние
  как есть: строки в хранилище живут дольше кода.
- `%Core.Es.Personal.Destroyed{}` на ПДн-месте нагрузки — `evolve/2` MUST принимать, `decide/2`
  команды, которой нужно уничтоженное значение, отвечает доменной ошибкой:
  `23-personal-data.md`, «Уничтоженное ПДн-значение».
- Клаузы `decide/2` группируются по команде, клаузы `evolve/2` — по событию: клаузы одной группы
  MUST идти подряд, порядок групп свободный. Клауза на несколько команд (`%command{} when command
  in @on_existing`) MAY стоять только головной или хвостовой группой. Маркеры `# ---` и
  `# ===== … =====` между группами MUST NOT: это клаузы одной функции. Пустая строка группу не
  размечает — однострочные клаузы соседних групп идут подряд («Однострочные клаузы»,
  `20-agreements.md`).

Проверяется: `CompileError` в `use Core.Es.Aggregate` без `id` / `version` в `defstruct`, у
структуры по полям — поле состояния, кроме `id`, без `optional: true` и без `default:`, и
`events:`; предупреждение при сборке — у `draft` нагрузка другого события, `draft()` у события
с нагрузкой или `draft(payload)` у события без неё; на строке `use Core.Es.Aggregate.Repo` — у
`evolve/2` нет clause события кодека, опечатка в ключе `%{state | …}` или в поле нагрузки без
паттерна `%Payload{}` (`make consumer-check`); `FunctionClauseError` при исполнении команды —
черновик события не из кодека агрегата; `ArgumentError` на причину не `%Core.Error{}` из
`decide/2` — только тест агрегата. `evolve/2` на `%Destroyed{}` не проверяет ни сборка, ни
case — только тест агрегата (`19-testing.md`, «Event-sourced агрегат»).

```elixir
# плохо — голова evolve проверяет статус: инвариант ушёл из decide, а событие при другом
# статусе роняет свёртку — проверка полноты при сборке этого не видит
def evolve(%__MODULE__{status: :open} = state, %Event.Frozen{}), do: %{state | status: :frozen}

# плохо — decide собирает событие и нумерует версию сам
def decide(%Cmd.Freeze{} = cmd, state),
  do: {:ok, [Event.Frozen.new(state.id, Version.next(state.version), cmd.by, cmd.at)]}

# плохо — кортеж вручную: нагрузку другого события сборка не заметит
def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
  do: {:ok, [{Event.Renamed, Event.Opened.Payload.new(name)}]}

# плохо — модуль события в переменной: сборка не проверяет ни арность, ни нагрузку
Enum.map(role_ids, &event.draft(&1))

# хорошо — решение в decide, черновик от события, evolve только применяет событие
def decide(%Cmd.Freeze{}, %__MODULE__{version: nil}),
  do: {:error, Errors.domain(__MODULE__, :not_found, nil)}

def decide(%Cmd.Freeze{}, %__MODULE__{status: :open}), do: {:ok, [Event.Frozen.draft()]}

def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
  do: {:ok, [Event.Renamed.draft(Event.Renamed.Payload.new(name))]}

# список черновиков — захват у литерала события: неверную арность сборка ловит
Enum.map(role_ids, &Event.RoleGranted.draft/1)

def evolve(state, %Event.Frozen{}), do: %{state | status: :frozen}
```

```elixir
# плохо — общая клауза `not_found` стоит между группами, группу `Rename` разрывает `SetHolder`
def decide(%Cmd.Open{name: name}, %__MODULE__{version: nil}),
  do: {:ok, [Event.Opened.draft(Event.Opened.Payload.new(name))]}

def decide(%command{}, %__MODULE__{version: nil}) when command in @on_existing,
  do: {:error, Errors.domain(__MODULE__, :not_found, nil)}

def decide(%Cmd.Rename{name: name}, %__MODULE__{name: name}), do: {:ok, []}
def decide(%Cmd.SetHolder{holder: holder}, %__MODULE__{holder: holder}), do: {:ok, []}

def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
  do: {:ok, [Event.Renamed.draft(Event.Renamed.Payload.new(name))]}

# хорошо — общие клаузы в голове и хвосте, клаузы каждой команды подряд
def decide(%command{}, %__MODULE__{version: nil}) when command in @on_existing,
  do: {:error, Errors.domain(__MODULE__, :not_found, nil)}

def decide(%Cmd.Open{name: name}, %__MODULE__{version: nil}),
  do: {:ok, [Event.Opened.draft(Event.Opened.Payload.new(name))]}

def decide(%Cmd.Rename{name: name}, %__MODULE__{name: name}), do: {:ok, []}

def decide(%Cmd.Rename{name: name}, %__MODULE__{status: :open}),
  do: {:ok, [Event.Renamed.draft(Event.Renamed.Payload.new(name))]}

def decide(%Cmd.SetHolder{holder: holder}, %__MODULE__{holder: holder}), do: {:ok, []}
def decide(%Cmd.Freeze{}, %__MODULE__{status: :open}), do: {:ok, [Event.Frozen.draft()]}

def decide(%command{}, %__MODULE__{} = state) when command in @on_existing,
  do: {:error, Errors.domain(__MODULE__, :invalid_status, %{status: state.status})}
```

### Команда

Команда event-sourced агрегата — `<Aggregate>.Cmd.<Name>` с `use Core.Es.Cmd`: struct из Prim
без логики. `by` (Prim автора событий агрегата) и `at` (`%Es.Event.At{}`) MUST быть в
`@enforce_keys`: автор и момент события — данные команды, а не `Context` и не часы библиотеки.
Struct команды MAY быть структурой по полям («Структура по полям (`Core.Struct`)») — тогда `by` и
`at` объявляются без `default:` — или ручным `defstruct`, который перечисляет их в
`@enforce_keys` сам. Поле `typespec:` у команды допустимо: команда — структура по полям, `by` и
`at` остаются обязательными, а `t()` — структурная проекция записи с AST поля (у команды без
`typespec:` тип прежний). Сборка команды в usecase —
`deps/core/docs/rules/app/11-domain.md`, «Агрегаты».

Команда — вход записи: её `@type t` — проекция записи без `Core.Es.Personal.Destroyed.t()` на
ПДн-местах, даже если поле объявлено персональным Prim'ом; `write_t()` равен `t()`, защиту даёт
этот узкий тип («Структура по полям (`Core.Struct`)»). Поле с `personal: true` у команды MUST NOT —
ни у её поля, ни у поля сущности `entity:` в её значении на любой глубине: ПДн-место команда не
читает. Персональные Prim без `personal: true` у команды допустимы: пишутся они открыто, а
уничтоженного значения у типа записи нет. Сущность с ПДн-местами — тип состояния, а не команды
(ADR-0092, ADR-0097). Поле событий `events:` у команды MUST NOT: события порождает `decide/2`
агрегата.

Проверяется: `CompileError` в `use Core.Es.Cmd` — `by` или `at` не в `@enforce_keys`;
`personal: true` у поля команды по полям или у поля сущности `entity:`, собранной `Core.Struct`, в
её значении (кроме вариантов `union:` и ручного struct); `events:` у команды по полям.

```elixir
defmodule Project.Domain.<BC>.Account.Cmd.Rename do
  use Core.Es.Cmd

  use Core.Struct,
    fields: [
      name: [prim: Project.Domain.<BC>.Account.Name],
      at: [prim: Core.Es.Event.At],
      by: [prim: Project.Domain.<BC>.Values.UserID]
    ]
end

# ручной struct — `at` и `by` перечислены в `@enforce_keys`
defmodule Project.Domain.<BC>.Account.Cmd.Rename do
  use Core.Es.Cmd

  @enforce_keys ~w(name at by)a
  defstruct @enforce_keys
end
```

### Агрегат vs View

Агрегат — write-модель: доменные Prim, инварианты, мутации, события. Read-путь работает не с
ним (read-модель без таблицы сворачивает агрегаты внутри своего `ReadRepo` и наружу их не отдаёт;
если её не отдаёт граница, она MAY вернуть неизменяемое доменное значение —
`deps/core/docs/rules/app/13-repos.md`, «Read-модель»), а с **представлением**
(`<BC>.<ReadModel>.View`, в подкаталог актора — вместе со своей формой) — структурой из примитивных
значений (`String.t()`, `DateTime.t()`, `Decimal.t()`, `pos_integer()`, атомы `Core.Enum`).
View — не домен: инвариантов не держит и мутаций не имеет.

Полные правила View, его кодека и канонической схемы таблицы — «View (read-модель)» и «Schema» в
`13-repos.md`.

## Context

`%Context{data: map}` + `exists?` / `find` / `get` / `get!` / `put` / `delete`. Ключ — атом: словарь
ключей закрыт кодом, а не приходит извне. `inspect/1` печатает только список ключей — контекст
целиком уходит в crash-репорты OTP-процессов, а его значения чувствительны (`12-errors.md`).

`Context.Accessor` — типизированный доступ к ключу (пример:
`Project.Domain.<BC>.<Aggregate>.Current` с `use Core.Context.Accessor` → `:current_user_id`):

- `key:` (обязательна) — атом ключа;
- `type:` — модуль значения; спеки сужаются до `<Mod>.t()`, а `put/2` принимает только
  `%<Mod>{}`. Без `type:` значение остаётся `term()`;
- сгенерированные `exists?/1`, `find/1`, `get/1`, `get!/1`, `put/2`, `delete/1` —
  `defoverridable`; макрос инжектирует `alias Core.Context` и `alias Core.Error`.

Конкретный ключ контекста живёт у владельца значения: модуль с `use Core.Context.Accessor` MUST
называться `<Owner>.<Ключ>` и лежать в `<owner>/__ctx__.ex` — одном файле всех аксессоров
владельца. Файл начинается с `alias <Owner>` (полное имя владельца), модули — верхнеуровневые
`defmodule <Owner>.<Ключ>`; сегмент `ContextKey` в имени и отдельный файл аксессора MUST NOT.
`Core.Context` и `Context.Accessor` — носитель и builder, своих ключей не заводят. У библиотеки
владелец ключей конверта — `Core.Es.Event` (`Core.Es.Event.{Operation,Session,Basis}` в
`lib/core/es/event/__ctx__.ex`); у приложения — аккаунт-агрегат или подсистема
(`deps/core/docs/rules/app/11-domain.md`, «Context»). Имя `<Owner>.<Ключ>`, файл `__ctx__.ex` и
каталог владельца проверяет правило `context-key` (`scripts/boundary_lint.exs`): в библиотеке —
`make boundary-check`, у потребителя — `boundary-check` (`boundary_lint --consumer`); только `lib/`.
Решение — ADR-0126.

Позиция `%Context{}` в сигнатуре публичных usecase/repo-функций — `20-agreements.md`.

`Context.new` — низкоуровневая сборка и default в Core. Как приложение собирает контекст и сколько
он живёт — `deps/core/docs/rules/app/11-domain.md`, «Context».

## Es.Event

`use Es.Event, family:, payload:` — builder события версионированного агрегата. `family:` —
семейство событий агрегата («Семейство событий (`Core.Es.Event.Family`)»): Prim агрегата и
автора событие берёт у него. `aggregate_id:` / `by:` у события — `CompileError` с недостающими и
неизвестными опциями (решение — ADR-0084).

Сгенерированные поля: `id`, `payload`, `aggregate_id`, `aggregate_version`, `at`, `by`; ещё
`operation_id`, `session_id`, `basis_id` (default `nil`) — `14-events-outbox.md`, «Операция, сеанс
инициатора и основание».

Wire-имя события (**единственный источник**) — `tags:` в `<Aggregate>.Event.Codec` (`type/1`,
`types/0`; `@tag_by_mod` в примерах).

`payload:` — модуль `Payload` или `nil` (событие без нагрузки).

```elixir
defmodule Created do
  defmodule Payload do
    defstruct [:name]
    def new(%Agg.Name{} = name), do: %__MODULE__{name: name}
  end

  use Core.Es.Event,
    family: Agg.Event,
    payload: Payload
end
```

`use Es.Event` дополнительно генерирует интроспекцию (`__es_payload__/0`, `__es_aggregate_id__/0`,
`__es_by__/0`, `__es_family__/0`) — по ней `<Aggregate>.Event.Codec` сверяет, что событие из
`tags:` — из его семейства, и обслуживает события без нагрузки сам. Черновик события для
`decide/2` агрегата — тоже `use Es.Event`: `draft/1` у события с нагрузкой, `draft/0` без неё
(«Event-sourced»).

Dump/load событий — только через фасад («Dump/load только через фасад»).

### Семейство событий (`Core.Es.Event.Family`)

Семейство `<Aggregate>.Event` — union событий одного владельца потока — объявляет связи агрегата
один раз, событие ссылается на него `family:`:

```elixir
defmodule Agg.Event do
  use Core.Es.Event.Family,
    aggregate: Agg,
    aggregate_id: Agg.ID,
    by: User.ID,
    codec: Agg.Event.Codec

  @type t :: Agg.Event.Created.t() | Agg.Event.Closed.t()
end
```

- Опции обязательны. `aggregate_id:` / `by:` — Prim, их значения событие запекает в головы
  `new/5,6`, `@type t` и `@spec`: чужой ID или автор в `Event.X.new` — предупреждение при сборке
  вызывающего (`make consumer-check`)
- `aggregate:` — владелец потока: event-sourced агрегат, state-stored сущность или
  `Core.Es.Personal`; `codec:` — кодек событий семейства. Обе — атомы без загрузки (runtime-ссылка):
  compile-цикла семейство ↔ кодек / агрегат ссылка не создаёт, и правка кодека или агрегата
  семейство не перекомпилирует; при этом семейство входит в цикл перекомпиляции владельца
  (ADR-0084, «Цена»)
- `@type t` пишет автор; без него — `CompileError`
- Ссылки сверяются после сборки всех модулей — предупреждение сборки с файлом семейства:
  `aggregate:` не найден; `codec:` — не кодек этого семейства; event-sourced владелец объявляет
  другой `event_codec:`. С `--warnings-as-errors` сборка падает
- Одно семейство — один владелец потока: семейство, которое делят два агрегата с репозиториями,
  разделяется. Write-репозиторий (`Es.Aggregate.Repo.Pg`, `Repo.Pg.StateStored`) сверяет
  `aggregate:` семейства кодека со своим агрегатом или сущностью — `CompileError` на строке `use`

Интроспекция — `__es_aggregate__/0`, `__es_aggregate_id__/0`, `__es_by__/0`, `__es_codec__/0`.
Раскладка семейства у потребителя — `deps/core/docs/rules/app/13-repos.md`, «Событие и команда».

Проверяется: `test/core/es/event/family_test.exs`.

### Нагрузка по полям (`Core.Es.Event.Payload`)

Нагрузка, чья wire-форма повторяет поля один к одному, объявляется спекой полей — той же, что у
плагина («Плагин по полям»), без `default:` и `validate:` (решение — ADR-0056):

```elixir
defmodule Renamed do
  defmodule Payload do
    use Core.Es.Event.Payload,
      fields: [name: [prim: Agg.Name], note: [prim: Agg.Note, optional: true]]
  end

  use Core.Es.Event,
    family: Agg.Event,
    payload: Payload
end
```

- Порождаются `@enforce_keys` (все поля, кроме `optional: true`), `defstruct`, `@type t` по видам
  полей и позиционный `new/N` в порядке объявления. Голова `new` закрывает вид каждого поля, как
  голова `dump/2` плагина (у `union:` — `is_struct`): нагрузка не того Prim в
  `Event.X.draft(Event.X.Payload.new(...))` — предупреждение при сборке вызывающего
  (`make consumer-check`)
- `<Aggregate>.Event.Codec` сам выводит клаузы нагрузки такого события из её `__core_fields__/0`;
  конверт тот же, что у плагина по полям с теми же ключами
- `default:`, `validate:` и `typespec:` — `CompileError`: событие развивается новым тегом и
  апкастом (`14-events-outbox.md`, «Совместимость событий»), а не дефолтом; `validate:` — потому
  что событие — факт, правило проверяет `decide` до записи, а история чинится апкастом тега или
  миграцией строк, а не флагом «не проверять»; `typespec:` — потому что у нагрузки есть wire и
  поле без wire потеряло бы форму
- Нагрузка-структура (`payload: Address`) с `validate:` — `CompileError` в `use Core.Es.Event`:
  тот же текст, что у `validate:` в `use Core.Es.Event.Payload`; вложенная `entity:` проверяется
  своим плагином
- Поля `set:` и `map:` — с тем же типом и wire, что у плагина («Плагин по полям»);
  голова `new/N` закрывает множество `MapSet`, словарь — map не struct. ПДн в элементе и значении,
  непрозрачный тип и `set:`/`map:` с ПДн — `23-personal-data.md`, «ПДн-место»
- В фасаде нагрузка не регистрируется — её кодирует кодек события. Нагрузка — структура
  доменного типа со своим плагином; нестандартная wire-форма — «Нагрузка-сущность» ниже
- ПДн-значение — ПДн-место (`personal: true` у Prim или поля, `subject:` — субъект):
  `23-personal-data.md`, «ПДн-место» и «Уничтоженное ПДн-значение»

### Нагрузка-Prim и `Es.ValueChanged`

Клаузы нагрузки `<Aggregate>.Event.Codec` выводит сам ещё для двух видов нагрузки — так же, как для
нагрузки по полям.

- Нагрузка-Prim (`payload: Agg.RoleID`) — `codec.dump(payload)` / `codec.load(Prim, wire)`: в
  конверте голое значение
- `use Core.Es.ValueChanged, type:, nilable:` — map `%{"old_value" => …, "new_value" => …}` по
  спеке полей из `type:`: Prim → `prim:`, `Core.Enum` → `enum:` (атом в wire, `cast` при загрузке),
  иначе `entity:`; `nilable: true` → `optional: true`. Голова `new/2` закрывает тот же вид
  значения (`%Type{}`, атом у enum, `nil` при `nilable: true`)

### Нагрузка-сущность

Нагрузку любого другого вида — struct сущности или структуру доменного типа —
`<Aggregate>.Event.Codec` передаёт фасаду целиком: `codec.dump(payload)` /
`codec.load(Payload, wire)`. Её wire-форму задаёт плагин её типа — по полям или ручной (ADR-0060).

- Событие объявляет структуру доменного типа нагрузкой прямо: `payload: Address`, а не модуль
  `Payload`, повторяющий его поля
- Нестандартная wire-форма нагрузки — ручной плагин её типа, а не код в кодеке событий:
  `dump_payload/2` или `load_payload/3` в модуле `use Core.Es.Event.Codec` — `CompileError`, у
  нагрузки один источник wire
- Тип нагрузки MUST обслуживать плагин того же фасада, что и кодек событий. Проверяется:
  `CompileError` сборки фасада с типом нагрузки и кодеком событий

Уникальность и квалификация wire-тега — `14-events-outbox.md`, «Domain events».

Записанное событие неизменяемо: несовместимая правка тега или нагрузки — новый тег плюс апкаст
(`14-events-outbox.md`, «Совместимость событий»; там же golden-фикстуры).

Детали flush / outbox — `14-events-outbox.md`.

## Подписи

Подписи событий для человека объявляются отдельными `use Core.Labels.*` после основного `use`
модуля, а не опциями `Core.Es.Event` и `Core.Es.Event.Payload` (ADR-0063). Модуль без них
собирается как прежде. Термины — `CONTEXT.md`, «Подписи».

```elixir
defmodule Renamed do
  defmodule Payload do
    use Core.Es.Event.Payload,
      fields: [name: [prim: Agg.Name], source: [type: :string]]

    use Core.Labels.Fields,
      labels: [name: "Название", source: :hidden]
  end

  use Core.Es.Event,
    family: Agg.Event,
    payload: Payload

  use Core.Labels.Event,
    title: "Запись переименована"
end
```

Ошибки сборки объявлений — `CompileError`; опции `use` проверяет `Core.Helper.Opts.validate!/4`,
текст подписи и keyword-список решений без повторов — `Core.Labels.Check`. Своя проверка текста
или опций в модуле объявления MUST NOT.

### Название события (`Core.Labels.Event`)

- `title:` обязательна — непустая строка
- `payload:` — подпись нагрузки-Prim: у неё обязательна, у нагрузки-struct'а и у события без
  нагрузки — `CompileError`; нагрузку-struct подписывает `Core.Labels.Fields`
- нагрузка-struct без `use Core.Labels.Fields` — `CompileError`
- `use` вне модуля `use Core.Es.Event` — `CompileError`: хост проверяется по интроспекции события

Проверяется: `test/core/labels/event_test.exs`.

### Подписи полей (`Core.Labels.Fields`)

`labels:` — решение по каждому полю struct'а: подпись или `:hidden`. У нагрузки
`Core.Es.Event.Payload`, у структуры по полям («Структура по полям (`Core.Struct`)») и у `Core.View`
вид поля в сведениях берётся из их спеки, в объявлении подписей его нет.

- Полнота — на `@after_compile`: поле без решения и подпись поля вне struct'а — `CompileError`
- Вид поля, которого сведения не интерпретируют (`view:`, `form:`, `jsonb:`, `typespec:`), у
  видимого поля декларативного хоста — `CompileError` с именем хоста, поля и вида; у `typespec:`
  подсказка — `:hidden`. Скрытое поле (`:hidden`) с таким видом законно и в `specs/1` не входит.
  View с полями только общих видов подписывается как любой декларативный хост
- Повтор поля, пустая или не строковая подпись — `CompileError`
- Свободная map (`type: :map`) с id в ключах выходит подписями поля, ключа и значения —
  `[label:, key:, value:]`, иначе `:hidden`; подпись строкой у map'ы, подписи ключа и значения у
  поля, которое не map'а и не словарь, ключ вне `label:` / `key:` / `value:` и пустая подпись в них
  — `CompileError`
- Список map'ов (`list: [type: :map]`) — только `:hidden`: подписей ключа и значения у списка нет,
  видимый список map'ов — `CompileError`; так же — множество map'ов (`set: [type: :map]`) и словарь
  со значением `type: :map`
- Поле-множество (`set:`) подписывается строкой, как список: элементы выходят в сведения по своему
  виду без подписи
- Поле-словарь (`map:`) подписывается строкой либо подписями ключа и значения
  `[label:, key:, value:]`: у пары две роли, и роль значения по виду не угадать («Позиция → 3»).
  Ключ и значение выходят по своим видам, с подписями — каждая сторона со своей. Словарь внутри
  `list:`, `set:` и значения `map:` подписей сторон не несёт: подписи ключа и значения у него
  — `CompileError`
- Вложенный struct (`entity:`) без `use Core.Labels.Fields` — `CompileError`
- `use` не после `use Core.Es.Event.Payload`, `use Core.Struct` или `use Core.View` и без
  `fields:` — `CompileError`

Ключи и значения свободной map'ы с подписями `[label:, key:, value:]` MUST укладываться в виды,
которые сведения выводят по самому значению (Prim, строка, число, `boolean`, `nil` — «Сведения
события»). У map'ы, где ключ или значение — список, map'а или struct не-Prim, решение MUST быть
`:hidden`: сборка и ратчет вид значения не проверяют, а страница событий на нём падает.

```elixir
# плохо — значения map'ы списки (%{"a" => [1, 2]}): страница событий падает
use Core.Labels.Fields,
  labels: [options: [label: "Параметры", key: "Параметр", value: "Значение"]]

# хорошо
use Core.Labels.Fields,
  labels: [options: :hidden]
```

Struct без спеки полей (ручной `defstruct`) — нагрузка с ручным плагином кодека, вложенный struct
сведений, вариант семейства — объявляет спеку **видимых** полей `fields:` на языке плагина по полям
(«Плагин по полям»). Её разбирает общий конструктор `Core.Field`; копия разбора в
подсистеме MUST NOT: язык спеки один, и новый вид плагина иначе разошёлся бы с подписями. Сверх
языка плагина — вид `text:`: захват функции арности 1, значение выходит текстом её результата;
так подписывается значение без собственного модуля — поле с одним из двух struct'ов, список
открытых атомов.

```elixir
defmodule Address do
  defstruct [:city, :origin, :tags, :checksum]

  use Core.Labels.Fields,
    fields: [
      city: [prim: Agg.City],
      origin: [text: &__MODULE__.origin_text/1],
      tags: [list: [text: &Atom.to_string/1]]
    ],
    labels: [city: "Город", origin: "Источник", tags: "Метки", checksum: :hidden]
end
```

- Спека поля и у нагрузки события или структуры по полям, и в `fields:` — `CompileError`: у вида
  поля один источник
- Видимое поле без спеки, спека скрытого поля или поля вне struct'а — `CompileError`
- `text:` не захватом функции арности 1, `text:` / `list: [text: …]` / `set: [text: …]` с другими
  ключами — `CompileError`
- Без `labels:` и `change:`, модуль без struct'а — `CompileError`

Нагрузка «было → стало» объявляет вместо `labels:` одну подпись изменения `change:` — ровно одна из
двух опций: изменение выходит в сведения одним сведением, а не двумя полями. Вид значения у
`Core.Es.ValueChanged` берётся из его `type:`, у структуры по полям — из спеки `old_value` /
`new_value`; у ручного struct'а с этими полями его задаёт `value:` — спека одного значения на языке
`fields:`, вместе с `text:`.

```elixir
defmodule Payload do
  use Core.Es.ValueChanged,
    type: Agg.Name

  use Core.Labels.Fields,
    change: "Название"
end

defmodule Payload do
  defstruct [:old_value, :new_value]

  use Core.Labels.Fields,
    change: "Метки",
    value: [list: [text: &Atom.to_string/1]]
end
```

- `labels:` вместе с `change:`, `fields:` вместе с `change:` — `CompileError`
- Ручной struct изменения без `value:`, `value:` у `Core.Es.ValueChanged` (у вида значения один
  источник — `type:`) или у структуры по полям (её спека), `value:` без `change:`, разный вид
  `old_value` и `new_value` у структуры по полям — `CompileError`
- Struct без `old_value` / `new_value` или с полями вне них под `change:`, пустая подпись
  изменения — `CompileError`
- `use` под `change:` не после `use Core.Es.ValueChanged` или `defstruct` — `CompileError`: иначе
  `Core.Es.ValueChanged` ниже сошёл бы за ручной struct
- Значение изменения — map'а или список, множество или словарь map'ов на любой глубине —
  `CompileError` со своим сообщением: у изменения не задаются ни `[label:, key:, value:]`, ни
  `:hidden`, и в сведения оно не выходит
- Вложенный struct без `use Core.Labels.Fields` в виде значения — `CompileError`, как у поля

Интроспекция:

- `specs/1` — спека видимых полей в порядке объявления: спеки нагрузки или `fields:`; у изменения —
  пусто
- `change/1` — подпись и вид значения изменения или `nil` у struct'а с подписями полей
- `paths/1` — подписи видимых полей типа по пути поля (`[:address, :city]`), без значения: поля
  вложенного struct'а — под путём своего поля, поля элемента списка struct'ов — под путём списка;
  `union:` даёт только свою подпись — варианты по типу не известны; map'а с id в ключах — подпись
  поля `label:`

Проверяется: `test/core/labels/fields_test.exs`.

### Подписи значений (`Core.Labels.Values`)

`use Core.Labels.Values, labels:` в Enum после `use Core.Enum` — подпись каждого значения. Порождает
`label/1` — подпись значения — и `labels/0` — пары «значение — подпись» в порядке `values/0`, а не
`labels:`.

```elixir
use Core.Enum,
  name: first_line(@moduledoc),
  values: ~w(active closed)a

use Core.Labels.Values,
  labels: [active: "Активна", closed: "Закрыта"]
```

- `label/1` принимает только значения Enum: голова закрывает домен, иное — `FunctionClauseError`, а
  при известном значении — предупреждение компилятора
- Значение без подписи и подпись вне Enum — `CompileError`
- Повтор значения, пустая или не строковая подпись, `labels:` не keyword-списком — `CompileError`
- `use` не после `use Core.Enum` — `CompileError`

Поле нагрузки вида `enum:` выходит в сведения текстом — подписью значения.

Проверяется: `test/core/labels/values_test.exs`; вывод типов — `make consumer-check`.

### Вид id (`Core.Labels.ID`)

`use Core.Labels.ID` в Prim-идентификаторе после `use Core.Prim.*` — как id выходит в сведения:

| `kind:` | В сведениях | Опции |
|---|---|---|
| `:ref` | ссылка на запись `%{kind: :ref, entity: вид записи, value: id}` | `entity:` — атом, `resolver:` |
| `:user` | ссылка на учётную запись `%{kind: :user, value: id}` | `resolver:` |
| `:id` | только id — `%{kind: :text, value: id}`, без похода в резолвер | — |

```elixir
use Core.Prim.UUID,
  name: "Счёт",
  version: 7

use Core.Labels.ID,
  kind: :ref,
  entity: :account,
  resolver: Agg.Resolver
```

Вид записи — атом, не wire-строка: camelCase на wire делает wire. Резолвер — модуль
контекста-владельца записи с `@behaviour Core.Labels.Resolver` (`<Aggregate>.Resolver` или
`<ReadModel>.Resolver`), который отдаёт текущее имя записи по id.

- `kind:` вне `~w(ref user id)a`, отсутствие `kind:` — `CompileError`
- `entity:` — атом, обязателен у `:ref`, у `:user` и `:id` — `CompileError`
- `resolver:` — модуль, обязателен у `:ref` и `:user`, у `:id` — `CompileError`
- `use` не после `use Core.Prim.*` и вместе с `use Core.Labels.Text` — `CompileError`: у значения
  один способ выйти в сведения

`Core.Labels.ID.find/1` — объявление по модулю или `nil`.

Проверяется: `test/core/labels/id_test.exs`.

### Prim текстом (`Core.Labels.Text`)

`use Core.Labels.Text, with:` в Prim после `use Core.Prim.*` — функция текста: Prim, значение
которого — машинный код, выходит в сведения видом `:text` с её результатом. Функция получает Prim,
`nil` ей не передаётся.

```elixir
use Core.Prim.String,
  name: "Валюта",
  len: 3

use Core.Labels.Text,
  with: &Agg.Currency.title/1
```

- `with:` не захватом функции арности 1 (`&Mod.fun/1`) — `CompileError`: анонимная функция модуля,
  который ещё собирается, в атрибут не сохраняется
- `use` не после `use Core.Prim.*` и вместе с `use Core.Labels.ID` — `CompileError`

`Core.Labels.Text.find/1` — функция по модулю или `nil`.

Проверяется: `test/core/labels/text_test.exs`.

### Сведения события (`Core.Labels.Details`)

`Details.build/1` — чистая функция «событие → `{название, сведения}`». Сведение —
`%{label, kind, value}`, значение — Prim как есть: дампа нет, в JSON его переводит wire.

| `kind` | Спека поля |
|---|---|
| `:text` | Prim `:string`; `type: :string`; `type: :boolean` — «Да» / «Нет»; `enum:` — подпись значения; `text:` и Prim с `Core.Labels.Text` — результат функции; id `kind: :id` |
| `:number` | Prim `:integer`, `:decimal`; `type:` целого |
| `:date`, `:datetime` | Prim `:date`, `:datetime` |
| `:user` | id `kind: :user` |
| `:ref` | id `kind: :ref`; рядом `entity` — вид записи |
| `:group` | `entity:` — сведения вложенного struct'а; `union:` — сведения полей варианта-struct по его `Core.Labels.Fields`, вариант-Prim — лист по спеке модуля варианта (`ADR-0098`) |
| `:list` | `list:` — элементы `%{kind, value}` вида спеки элемента, без подписи; map'а с `[label:, key:, value:]` — группы «ключ — значение» |
| `:set` | `set:` — элементы `%{kind, value}` вида спеки элемента, без подписи, по возрастанию значения (даты — хронологически, числа — по величине) |
| `:map` | `map:` — пары `%{key, value}`: ключ и значение — `%{kind, value}` своих видов; с подписями ключа и значения — `%{label, kind, value}`; пары по возрастанию ключа |
| `:change` | struct изменения (`change:`) — вместо `value` стороны `old` и `new`: `%{kind, value}` вида значения изменения, без подписи |
| `:destroyed` | уничтоженное ПДн-место — подпись без `value`; сторона изменения — `%{kind: :destroyed}` (`23-personal-data.md`, «Уничтоженное ПДн-значение») |

- Сведения идут в порядке спеки полей; `:hidden` в них не попадает
- Элементы `:set` и пары `:map` идут по возрастанию значения — порядок для человека: даты
  хронологически, числа по величине (`compare/2` у `Date`, `DateTime`, `Decimal`, …). С порядком
  wire множества (по JSON-кодировке элемента, «Плагин по полям») он сознательно
  расходится: у целых и `Decimal` wire упорядочен строкой (`10` раньше `2`), а сведения — нет
- Prim-композит (`Core.Prim.Compose`) выходит видом своего базового Prim: обёртка роли не меняет
  отображение. Вид id или текст базы действует и на композит: значение — база с объявлением, текст —
  функция от неё
- Map'а с id в ключах — список групп по паре: ключ с подписью `key:`, значение с подписью `value:`;
  вид каждого — по самому значению (Prim, строка, число, `boolean`, `nil`). Ссылками ключи выходят,
  только если нагрузку грузит ручной плагин с Prim в ключах: `type: :map` плагина по полям грузит
  map'у как есть, и ключи-строки выходят текстом
- Prim-идентификатор (`Core.Prim.UUID`) без `Core.Labels.ID` и `Core.Labels.Text` — `ArgumentError`
  с именем модуля: ошибка программиста, а не молчаливый текст
- Видимое семейство (`union:`) выводится по значению варианта: вариант-Prim — лист по спеке модуля
  варианта (объявления вида и текста действуют на него, включая композита), вариант-struct — группа
  его видимых полей (`ADR-0098`). Поле `union:` подписывается строкой, собственных подписей сторон
  у него нет: вариант-Prim объявляет вид или текст у себя, вариант-struct — решение по полям
- Поле без значения — `value: nil` со своим видом; нагрузка `nil` — пустые сведения; нагрузка-Prim —
  одно сведение с подписью `payload:`
- Struct изменения — одно сведение `%{label, kind: :change, old, new}`; сторона без значения —
  `value: nil`

Проверяется: `test/core/labels/details_test.exs`.

Сведения — проекция описания значения (`Core.Labels.Description`): объявленная видимая форма
обходится один раз, и вид, значение и ссылки листа MUST считаться с одного ответа правила вида Prim.
Словарь ссылок (`Core.Labels.Refs`) — вторая проекция того же описания: свой разбор узлов он
MUST NOT нести.

Проверяется: `test/core/labels/description_test.exs` — те же входы `Details.build/1` и
`Refs.get/2` на малом наборе.

Вид `type:` MUST задаваться на каждое значение `Core.Helper.FieldCheck.type_values/0`, отдельный
перечень видов MUST NOT: новый тип проверки полей иначе дошёл бы до сведений без вида.

Проверяется: сборка библиотеки — `Core.Labels.Description` берёт вид каждого значения
`type_values/0` через `Keyword.fetch!`.

### Словарь ссылок (`Core.Labels.Refs`)

`Refs.get/2` — словарь ссылок страницы событий: страница (`Core.Pagination.Result`), список событий
или событие и контекст → `Result.t(%{id => имя | nil})`. Имя по id отдаёт резолвер — модуль из
`resolver:` у `Core.Labels.ID`, реализующий `Core.Labels.Resolver`: один колбэк
`get_names(ids, context)`, контекст последним. Резолвер — обычный модуль контекста-владельца записи
(`<Aggregate>.Resolver` или `<ReadModel>.Resolver`); он MAY быть тонким фасадом над `ReadRepo`
своего контекста (экспортированным, если его читает и другой контекст) через
`Core.Config.repo!(ReadRepo)` — правила приложения — `deps/core/docs/rules/app/11-domain.md`,
«Резолвер подписей».

```elixir
defmodule Agg.Resolver do
  @behaviour Core.Labels.Resolver

  @impl true
  def get_names(ids, %Context{} = context), do: ...
end
```

- Id с резолвером (`kind: :ref`, `kind: :user`) находится у автора события и на любой глубине
  нагрузки: struct'ы, ключи и значения map'ы, списки, нагрузка-семейство, Prim-композит; остальные
  поля события (`aggregate_id`, `id`) в сведения не выходят и не обходятся
- Скрытые поля не обходятся: у struct'а с `use Core.Labels.Fields` обход идёт только по видимым
  полям (`Core.Labels.Fields.specs/1`) — у варианта семейства по его полям, у struct'а изменения по
  `old_value` / `new_value` — по тем же полям, что и сведения; struct без объявления полей обходится
  целиком. Id из поля `:hidden` резолверу не уходит, и его отказ страницу не роняет
- Значение `text:` не обходится: поле `text:` и `list: [text: …]`, у struct'а изменения со спекой
  значения `value: [text: …]` / `[list: [text: …]]` — ни `old_value`, ни `new_value`. Оно выходит в
  сведения текстом функции, и id в нём ссылкой не выходит. Словарь не шире сведений: для объявленной
  части это свойство конструкции — обе проекции идут по одному описанию значения; защитный суперсет
  словаря — struct без объявления полей и автор события, который в сведения не входит
- В `Date`, `DateTime`, `NaiveDateTime`, `Time`, `Decimal`, Prim без вида id, id `kind: :id` и
  Prim с `Core.Labels.Text` ссылки нет; вид модуля считается в описании значения один раз на лист
- Id группируются по резолверу, резолвер вызывается один раз на группу пачкой уникальных id: запрос
  на событие страница не делает
- Без id с резолвером — `{:ok, %{}}` без вызовов: страница без ссылок в базу не ходит
- Отказ резолвера — итог словаря: ссылка на незаведённую собственную запись контекста MUST NOT
  прятаться за `nil`; у записи без имени — `nil`
- Резолвер записей, которые приложение грузит из внешней системы, MAY отдать `nil` на id ещё не
  загруженной записи: ссылка законна, запись не пришла. Цена — мусорный id такой записи выходит как
  запись без имени

```elixir
# плохо — собственные записи контекста: незаведённый id прячется за «имени нет»
def get_names(ids, %Context{} = context) do
  names = names_by_id(ids, context)
  {:ok, Map.new(ids, &{&1, names[&1]})}
end

# хорошо
def get_names(ids, %Context{} = context) do
  names = names_by_id(ids, context)

  case Enum.reject(ids, &Map.has_key?(names, &1)) do
    [] -> {:ok, names}
    missing -> {:error, Error.domain(__MODULE__, :not_found, missing, message: "Запись не найдена")}
  end
end
```

Проверяется: `test/core/labels/refs_test.exs`.

### Wire сведений (`Core.Web.Event`, `labels: true`)

Домен JSON не знает: название и сведения на wire отдаёт событие страницы событий — модуль
приложения с `use Core.Web.Event` и `labels: true` (ADR-0066). Профиль кодека и ссылка на учётную
запись объявляются один раз на событие и сведения: автор события и учётная запись в сведениях
выходят одной формой.

```elixir
defmodule ProjectWeb.Schemas.Event do
  use Core.Web.Event,
    codec: Project.Codec.External,
    user_ref: [
      dump: &ProjectWeb.Presenters.User.ref/2,
      schema: ProjectWeb.Schemas.UserRef
    ],
    labels: true
end
```

- `codec:` — внешний профиль кодека (модуль с `dump/1`), `user_ref: [dump:]` — захват функции
  «дамп id, имя → map» арности 2; `labels:` — boolean, по умолчанию `false`; `labels: true` без
  `user_ref:` — `CompileError`
- `to_wire/2` (событие и словарь ссылок страницы) при `labels: true` добавляет к полям события
  `title` и `details`
- `to_wire_page/2` — страница событий (`%Core.Pagination.Result{}`) и контекст → `Result.t` со
  страницей `to_wire/2`: словарь ссылок `Core.Labels.Refs.get/2` собирается со всей страницы один
  раз, `total` и порядок сохраняются; отказ резолвера — итог функции
- Вид — строкой; `:number` — строкой с десятичной точкой (integer — `Integer.to_string/1`,
  decimal — нормальная запись, строка кодека — как есть); `:text`, `:date`, `:datetime` — Prim
  дампом `codec:`, строка — как есть
- `:ref` — `%{entity, id, name}`: вид записи — camelCase атома, id — дампом `codec:`; `:user` —
  результат `dump:` от дампа id и имени
- `:group`, `:list` и `:set` — рекурсивно; `:map` — пары
  `{"key": <сведение>, "value": <сведение>}`, ключ и значение — рекурсивно; `:change` —
  `%{label, kind: "change", old, new}`; у элемента списка и множества, ключа и значения пары и
  стороны изменения `label` нет
- Id, которого нет в словаре ссылок, — `ArgumentError`: словарь собирают с той же страницы событий
- Результат `to_wire/2` сужен в модуле приложения: опечатка в ключе и не событие на входе —
  предупреждение сборки потребителя
- При `open_api_spex` у приложения схема сведений — вложенный модуль `Detail` того же модуля
  (`oneOf` по видам с дискриминатором `kind`, `<Имя>Detail`, `<Имя>DetailText`, …), значение вида
  `user` — схема `user_ref: [schema:]`, обязательной тогда опции (`10-architecture.md`,
  «OpenAPI-схемы wire»)

Проверяется: `test/core/web/event/details_test.exs` — дамп каждого вида и его сверка со схемой;
`test/core/web/event_test.exs` — отказы сборки; сужение и сборка без `open_api_spex` —
`make consumer-check`.

### Ратчет полноты (`Core.Labels.CompletenessCase`)

Полноту объявлений на всём приложении держит case-модуль, а не сборка: она видит один модуль
(ADR-0063).

```elixir
defmodule Project.Labels.CompletenessTest do
  use Core.Labels.CompletenessCase,
    otp_app: :project,
    async: true
end
```

- `otp_app:` обязательна, `async:` — нет; иная опция — `CompileError`
- Модули — `:application.get_key/2`; кодеки — модули с интроспекцией кодека событий; состав
  семейства читается из реестра (`use Core.Union`), у семейства без реестра — из типов его
  Codec-плагина: новый кодек попадает под проверку без новой строки теста
- Обход идёт от событий кодеков по спеке нагрузки: во вложенные struct'ы, списки, множества, ключи
  и значения словарей (`map:`), варианты семейства; вариант-Prim — место `prim:`, вариант-struct —
  место `struct:`, скрытое поле-семейство не обходится. Чужие декларативные типы смешанного плагина
  (`types:` рядом с `union:`) вариантами не становятся — пробел атрибутируется полю объявления
- Автор события в сведения не выходит, но от его Prim (`by:` семейства) требуется
  `use Core.Labels.ID, kind: :user` с `resolver:`: событие страницы событий с подписями
  (`labels: true` требует `user_ref:`) дампит автора ссылкой на учётную запись с именем из словаря
  ссылок, а словарь находит только id с резолвером; автор вне словаря — `ArgumentError` на первом
  событии. Пробел — `{событие, :by, Prim автора}`
- Требуется название у каждого события, решение по полям у каждого достижимого struct'а, подписи у
  каждого Enum и вид или текст у каждого Prim-идентификатора, включая Prim-варианты видимого
  `union:`; Prim со своим kind (`Kind.of/1` — `{:custom, _}`) — пробел вида, как и id без вида; id в
  ключах и значениях свободной map'ы спеки не имеет и ратчетом не проверяется
- Спека видимых полей `fields:` варианта семейства совпадает с его декларацией
  (`__core_fields__/0`),
  кроме поля-дискриминатора; семейство с реестром проверяется и без своего плагина среди модулей
  `otp_app:`, провал — только семейство без реестра и без плагина
- Пустой обход — провал; числовых нижних границ нет
- Провал перечисляет все пробелы разом: модуль-владелец, поле и модуль без объявления

Проверяется: `test/core/labels/completeness_case_test.exs`,
`test/core/labels/completeness_case_family_test.exs`.

Нормы приложения, отдающего сведения событий, — `deps/core/docs/rules/app/11-domain.md`,
«Подписи»; место ратчета — `deps/core/docs/rules/app/19-testing.md`, «Ратчеты».

## Version

- `%Version{}` — целое ≥ 1; `next/1`.
- В repo/API также допустим `:current` («последняя версия»).
- `parse("*")` → `:current` (для `If-Match`).

## Pagination

`Pagination.Limit` / `Pagination.Offset` + `Pagination.Result.t(entity)`.

У `Limit` MUST быть `max:` — иначе клиент запросит страницу произвольного размера.
У `Offset` верхней границы нет намеренно: любой предел произволен, а от deep pagination
защищает переход на курсорную пагинацию, а не отказ на большом смещении.

Страница репозитория — `13-repos.md`, «Read (`<Aggregate>.ReadRepo`)»; разбор `limit` / `offset`
на HTTP — `deps/core/docs/rules/app/15-web-api.md`, «Controller».

## Result / Option

Combinators под CQS (`Result.and_then/2`, `Option.map/2` и т.п.). Использовать на границах (web →
Prim, nullable FK → Prim).

Формы результата названы типами `Core.Result` и `Core.Option`:

| Тип | Форма | Когда |
|---|---|---|
| `Result.t(a)` | `{:ok, a} \| {:error, Error.t()}` | значение `a`, ошибка библиотеки — частый случай |
| `Result.t(a, e)` | `{:ok, a} \| {:error, e}` | причина не `%Error{}`: `:none`, `{code, detail}`, `term()` |
| `Result.t()` | `Result.t(term(), Error.t())` | значение произвольно |
| `Result.unit()` | `:ok \| {:error, Error.t()}` | CQS-команда без возвращаемого значения |
| `Result.unit(e)` | `:ok \| {:error, e}` | то же, причина не `%Error{}` |
| `Option.t(a)` | `a \| nil` | опциональное значение |

Где эти типы обязательны вместо тапла — `20-agreements.md`, «Форма результата».

Состав обоих модулей — по назначению функции. Набор полон намеренно: соседняя функция
назначения есть всегда, и call site не проверяет это перед вызовом.

| Назначение | `Core.Result` |
|---|---|
| конструкторы | `ok/0`, `ok/1`, `error/1` |
| комбинаторы успеха | `map/2`, `and_then/2`, `map_or/3`, `map_or_else/3`, `and_/2` |
| комбинаторы ошибки | `map_error/2`, `or_/2`, `or_else/2` |
| эффект | `tap/2` |
| предикаты | `ok?/1`, `error?/1` |
| терминаторы | `unwrap!/1`, `unwrap_or/2`, `unwrap_or_else/2` |
| обход списка | `traverse/2`, `traverse_all/2` |
| конверсия | `to_option/1` |

| Назначение | `Core.Option` |
|---|---|
| комбинаторы | `map/2`, `or_/2`, `or_else/2` |
| предикат | `some?/1` |
| терминаторы | `unwrap!/1`, `unwrap_or/2`, `unwrap_or_else/2` |
| конверсии | `to_result/1` (valued), `to_unit/1` (unit, CQS) |

`unwrap!/1` — единственная bang-дверь обоих модулей; выбор safe против bang на call site —
`20-agreements.md`, «Safe vs bang».

Новая функция заводится по требованию call site и MUST занимать место в одной из строк
таблицы. Удаление публичной функции — ломающее изменение контракта: пункт CHANGELOG «Ломающие
изменения контракта» с «было → стало» на каждое имя. Ноль вызовов внутри `lib/` основанием для
удаления MUST NOT быть: модуль публичен для потребителя, которого библиотека знать не имеет
права (`10-architecture.md`), и срез использования по её коду вызовов у потребителя не видит.

```text
# плохо — функция убрана по нулю вызовов в lib/, у потребителя она есть, в CHANGELOG ни строки

# хорошо — «Ломающие изменения контракта»:
- `Result.expect!/2` удалён — вторая bang-дверь вела мимо `Exc`:
  было `Result.expect!(res, "нет значения")` → стало `Result.unwrap!(res)`
```

Предикаты `ok?/1` / `error?/1` / `some?/1` держатся в наборе для позиции функции-значения, где
матч не выражается; форму результата в своём коде MUST разбирать клозой или `case` / `with`
(`20-agreements.md`, «Паттерн-матчинг и арность»).

```elixir
# плохо — предикат вместо матча в своём коде
if Result.ok?(res),
  do: handle(res),
  else: :skip

# хорошо — предикат там, где нужна функция-значение
Enum.split_with(results, &Result.ok?/1)
```

Домен обоих обходов — список: `traverse/2` и `traverse_all/2` принимают `[a]`, а не
`Enumerable.t()`. Пачку иной формы (карта, `MapSet`, поток) call site MUST приводить к списку сам —
`Map.to_list/1`, `Map.values/1`, `Enum.to_list/1`. Так guard `is_list/1` держит связь «список на
входе → список на выходе», а промах виден предупреждением компиляции при известном типе входа.
Замеры call sites и отвергнутое расширение — ADR-0022.

```elixir
# плохо — карта прямо в обход: предупреждение инференса, а на dynamic-значении — отказ в рантайме
Result.traverse(params, &load_param(&1, codec))

# хорошо — приведение на call site; видно и то, что колбэк получает пары {k, v}
Result.traverse(Map.to_list(params), &load_param(&1, codec))
```

Проверяется: `test/core/result_test.exs`, тесты «traverse/2 rejects non-list at runtime» и
«traverse_all/2 rejects non-list at runtime».

Guard арности MUST стоять на **каждой** клозе функции и на каждом аргументе, который контракт
объявляет колбэком (у `map_or_else/3` их два), а не только там, где колбэк вызывается:
`is_function(fun, 0)` — у нуль-арных (`or_else/2`, `unwrap_or_else/2` обоих модулей),
`is_function(fun, 1)` — у остальных. Домен аргумента не зависит от формы результата на входе:
колбэк чужой арности недопустим по `@spec` на любой ветке. Без guard'а на клозе, которая колбэк
не зовёт, неверная арность проходит и сборку, и рантайм — функция молча отдаёт свой обычный
результат; с ним литеральный колбэк даёт предупреждение инференса на call site, а спрятанный за
`dynamic()` — `FunctionClauseError`.

```elixir
# плохо — guard только на клозе с вызовом: or_else(:ok, fn _ -> ... end) молча отдаёт :ok
def or_else(:ok, _fun), do: :ok
def or_else({:error, _reason}, fun) when is_function(fun, 0), do: fun.()

# хорошо — домен аргумента один на все формы входа
def or_else(:ok, fun) when is_function(fun, 0), do: :ok
def or_else({:error, _reason}, fun) when is_function(fun, 0), do: fun.()
```

Проверяется: `test/core/result_test.exs` и `test/core/option_test.exs`, тесты «отвергает колбэк
чужой арности»; снятие guard'а с любой клозы без вызова валит прогон.

Набор функций `Core.Result` делится по форме успеха на входе: функция, которой значение нужно,
на `:ok` даёт `FunctionClauseError`. Состав групп — таблица в `@moduledoc Core.Result`.

Проверяется: `test/core/result_test.exs`, тест «value ops reject unit at runtime».

## Связанные правила

- Архитектура / usecases — `10-architecture.md`
- Ошибки / `Exc` — `12-errors.md`
- Persist агрегатов — `13-repos.md`
- События и outbox — `14-events-outbox.md`
