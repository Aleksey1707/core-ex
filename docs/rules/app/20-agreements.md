# Соглашения приложения

- **Область.** Весь код приложения: пайплайн проверок, граф зависимостей, решения о
  производительности, настройки Credo, глоссарий, логи подсистем, прикладные соглашения по
  алиасам, инструменты агента.
- **Читать перед.** Любой правкой кода — за нормами оформления модуля, CQS, спек, логирования
  и safe / bang идти в свод библиотеки, за составом проверок — сюда.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Соглашения по коду общие для библиотеки и приложения, поэтому их дом —
`deps/core/docs/rules/20-agreements.md`: шапка модуля, CQS, load/save в одной функции,
`find` / `get` / `get!`, `@spec` и `@doc`, домен функции, алиасы, правило понижения,
разделители, `if`, safe
против bang, атомы из внешних данных, уровни и формат логирования. Здесь — то, что
специфично для приложения-потребителя.

Пересказывать нормы библиотеки таблицей «что нормируют там» MUST NOT: такая таблица — копия,
которая расходится с источником, а её роль исполняет ссылка выше.

## Пайплайн проверок

Запускай `make` сразу после внесения изменений; найденные ошибки MUST быть исправлены до
следующего шага работы.

Состав и порядок MUST быть одинаковы в `Makefile` и в `.pre-commit-config.yaml`:

```text
boundary-check → rules-check → layout-check → spec-check → format-check → compile → deps-clean →
dialyzer → test → credo → security → audit
```

| Шаг | Что проверяет |
|---|---|
| `boundary-check` | `deps/core/scripts/boundary_lint.exs --consumer lib test` — DI через `Core.Config.repo!/1` (`13-repos.md`); в `lib/` правила раскладки из таблицы маркеров `10-architecture.md`, «Отступление»: путь файла, оглавление и корень контекста, проекции, корень web, направления ролей внутри контекста (`aggregate-io`, `orchestration-location`); публичность модулей, направления между контекстами, циклы и ссылки точек входа на `ReadRepo`/`Repo`/`DAO` — ревью (`10-architecture.md`, «Публичность модулей и границы контекстов») |
| `rules-check` | `deps/core/scripts/rules_lint.exs --consumer` — форма локального свода, его карты и ссылки на оба яруса (`00-index.md`) |
| `layout-check` | `deps/core/scripts/layout_lint.exs` — разделители внутри модуля (`deps/core/docs/rules/20-agreements.md`) |
| `spec-check` | `deps/core/scripts/spec_lint.exs` — форма результата в типах через `Core.Result` (`deps/core/docs/rules/20-agreements.md`, «Форма результата») |
| `format-check` | `mix format --check-formatted` — падает, а не правит |
| `compile` | `--warnings-as-errors`: предупреждение компилятора — отказ сборки |
| `deps-clean` | `mix deps.clean --unused` |
| `dialyzer` | типы, `dialyzer.ignore.exs` |
| `test` | инфраструктура + `mix test` |
| `credo` | `mix credo --strict` |
| `security` | статический security-скан; проверенные ложные срабатывания помечаются с причиной |
| `audit` | известные CVE в зависимостях и отозванные пакеты |

- Порядок не произвольный: дешёвые проверки идут раньше дорогих, а линтеры — раньше
  компиляции, чтобы не ждать сборку ради замечания о форме.
- Шаги, чей скрипт приезжает из библиотеки (`boundary-check`, `rules-check`, `layout-check`,
  `spec-check`), MUST звать его из `deps/core/scripts/`, а не копировать к себе: правило и его
  проверка обновляются вместе.
- Пропустить шаг MUST NOT: пайплайн, разный в двух приложениях, перестаёт быть нормой и
  становится привычкой конкретного репозитория.
- `xref` в пайплайн не входит — это диагностика, а не гейт.
- Границы контекстов не требуют ни зависимости, ни компилятора в проекте: публичность модулей и
  направления между контекстами держат правила ролей и ревью (`10-architecture.md`, «Публичность
  модулей и границы контекстов»; ADR-0124).

## Граф зависимостей

Циклы компиляции не гейтятся. Направление зависимостей между контекстами держат правила ролей и
ревью (`10-architecture.md`, «Публичность модулей и границы контекстов»), роли внутри контекста —
`boundary_lint` на шаге `boundary-check` (`10-architecture.md`, «Роли внутри контекста»), а внутри
одного контекста цикл `<Aggregate> ↔ Event ↔ Event.Codec` структурен: агрегат объявляет Prim,
события ссылаются на них, кодек знает модули событий.

Ни одна из двух возможных метрик не отражает цену. Ратчет по числу циклов не различает
подмены: убрали один, завели другой — счётчик тот же. Ратчет по `--label compile-connected`
пришлось бы ставить на весь граф, и он падает с `--fail-above 0` уже сейчас.

Гейт заводится обратно, когда инкрементальная пересборка начнёт мешать работе, и мерить он
тогда MUST каскад, а не циклы. Перечень нынешних циклов в `DEBT.md` MUST NOT: их показывает
`make xref` (`00-index.md`, «`DEBT.md` приложения»).

| Команда | Что показывает |
|---|---|
| `make xref` | рёбра, циклы, топы входящих и исходящих |
| `mix xref graph --format cycles` | сами циклы и файлы в них |
| `mix xref graph --label compile-connected --sink <file>` | кто пересоберётся от правки файла |
| `mix compile --profile time` | где уходит время сборки |

## Решения о производительности

Механизм, единственная цель которого — скорость, вводится по замеру, а не по предположению:
снапшот, `<ReadRepo>.Cached`, мемоизация в ETS, денормализация read-модели, подбор `batch_size`
и `max_concurrency`. Каждый из них — вторая копия данных или второй путь кода, и без замера
неизвестно, окупает ли выигрыш эту цену.

- Включение снапшота и смена `every:` (`13-repos.md`, «Снапшоты»), включение `.Cached`
  (`16-caching.md`, «Чек-лист перед включением») MUST опираться на замер; прочие механизмы
  ради скорости — SHOULD.
- Норма действует на новое решение: уже включённый механизм переобосновывать не нужно, пока не
  меняется его параметр.

Замер — три шага:

| Шаг | Источник | Что даёт |
|---|---|---|
| повод | метрика prod (`21-observability.md`); у приложения без prod — нагрузочный сценарий | проблема есть, и на каких размерах |
| решение и параметр | сценарий benchee на размерах из повода | выигрыш механизма и значение параметра |
| проверка | та же метрика после выкладки | сбылось ли ожидание, записанное в коммит |

Сценарий без повода отвечает «быстрее ли», но не «нужно ли»: размеры, на которых он гоняется,
без метрики выбраны наугад.

- Зависимость — `{:benchee, "~> 1.5", only: :dev, runtime: false}`; сценарий —
  `bench/<тема>_bench.exs`, запуск — `mix run bench/<тема>_bench.exs` против dev-БД.
- Сценарий в пайплайн проверок и CI MUST NOT: время зависит от машины, и гейт по нему флакает.
- Сценарий остаётся в `bench/`: при смене нагрузки замер повторяется им же.
- Цифры замера (машина, размеры, итог) и ожидание для шага «проверка» MUST идти в описание
  коммита, который вводит механизм или меняет его параметр. Комментарий с цифрами у параметра —
  MUST NOT: цифры привязаны к машине и дате и в комментарии устаревают молча, а коммит
  находится `git blame` по строке параметра.

```text
# плохо — механизм без замера: проверить после выкладки нечего
account: enable snapshots

Streams are long, snapshots should help.

# хорошо — повод, замер, параметр и ожидание
account: enable snapshots every 100 events

Load p99 grew to 40 ms, fold events p99 is 600.
bench/snapshot_bench.exs, 8 cores, dev DB, load plain -> snapshot:
  N=10: 0.50 -> 0.81 ms; N=100: 1.99 -> 1.19 ms; N=1000: 16.65 -> 1.08 ms.
Load budget is 5 ms: plain load fits it up to N=100, hence every 100.
Expected after deploy: fold events p99 <= 100.
```

## Настройки Credo

Длина строки (`Readability.MaxLineLength`, ≤ 120) и разбиение литерала `Logger.*` —
`deps/core/docs/rules/20-agreements.md`, «Linters & Formatters» и «Логирование (`Logger`)».

Проверки сводов `CredoChecks.*` лежат в `deps/core/scripts/credo_checks.exs`: `.credo.exs`
подключает их строкой `requires: ["deps/core/scripts/credo_checks.exs"]`, без неё модулей
`CredoChecks.*` в `enabled:` нет.

Включены осознанно, потому что проверяют письменные правила:

| Чек | Правило |
|---|---|
| `Readability.Specs` | `@spec` у публичных функций; исключены `test/` и контроллеры (`**/controller.ex`) |
| `CredoChecks.UseOptsPerLine` | каждая опция `use`, в том числе единственная, — на своей строке (`deps/core/docs/rules/20-agreements.md`, «Стиль кодирования») |
| `CredoChecks.OptsSchema` | функция, читающая свои опции, без `@opts_schema` (`deps/core/docs/rules/20-agreements.md`, «Схема опций функции»); существующие нарушения — `ignore: ["path:fun/arity"]` («Схема опций и ратчет») |
| `CredoChecks.UseOpts` | опции `use`/builder мимо пролога `Core.Helper.Opts` (`deps/core/docs/rules/20-agreements.md`, «Опции `use`»); существующие нарушения — `ignore: ["path:fun/arity"]` («Схема опций и ратчет») |
| `CredoChecks.StartLinkOpts` | `def start_link(opts)` без `@opts_schema` (`deps/core/docs/rules/17-otp-concurrency.md`, «`init/1`»); существующие нарушения — `ignore: ["path:fun/arity"]` («Схема опций и ратчет») |
| `CredoChecks.OptsDisable` | `# credo:disable-for-*` для трёх проверок опций запрещён: законный способ подавления — `ignore:` («Схема опций и ратчет») |
| `CredoChecks.EnumValuesTable` | строка таблицы значений в `@moduledoc` у каждого значения `Core.Enum` (`deps/core/docs/rules/11-domain.md`, «Описание значений в `@moduledoc`»); область — `lib/` и `test/support/`: `{CredoChecks.EnumValuesTable, [files: %{included: ["lib/", "test/support/"]}]}` |
| `Warning.UnsafeToAtom` | атомы из внешних данных; исключён `test/` |
| `Warning.LeakyEnvironment` | утечка окружения в подпроцессы |
| `Warning.MixEnv` | runtime-конфиг вместо `Mix.env/0` |
| `Refactor.PassAsyncInTestCases` | явный `async:` в тестах (`deps/core/docs/rules/19-testing.md`) |
| `Refactor.IoPuts` | `Logger` вместо `IO.puts` (`deps/core/docs/rules/20-agreements.md`, «Логирование (`Logger`)»); исключены `test/` и пути задач релиза в корне — `lib/project_app/release.ex` и `lib/project_app/release/` — в релизе нет `Mix.shell()`, и ответ оператору задачи `ProjectApp.Release.*` печатает `IO.puts` |
| `Readability.AliasAs` | `as:` только у профилей Codec; `ignore:` называет ровно модули профилей Codec приложения — `Project.Codec.Internal`, `Project.Codec.External`, `Project.Codec.Prim.Internal`, `Project.Codec.Prim.External` |

Отключены осознанно:

| Чек | Почему |
|---|---|
| `Readability.Specs` в контроллерах | контракт экшена описывает `operation/2` (`15-web-api.md`); `Params`, `Presenters`, `Plugs` и прочий web — со `@spec`, как везде |
| `Readability.StrictModuleLayout` для `use`, атрибутов, вложенных модулей | их место диктует компилятор (`deps/core/docs/rules/20-agreements.md`, «Шапка модуля») |
| `Design.AliasUsage` | противоречит адресации через родителя: чек требует алиасить лист |
| `Consistency.UnusedVariableNames` | `_` и `_name` несут разный смысл: «значение не важно вообще» (`{:ok, _}`) против «не важно, но читателю стоит знать, что это» (`_reason`); чек требует единообразия при любой настройке и ловит только идиоматичные места |
| `Refactor.AppendSingleItem` | синтаксический: ловит `x ++ [:a]`, но пропускает соседнее `x ++ [:a, :b]` и не отличает горячий цикл от разовой сборки; там, где `++` нужен по порядку элементов, делает только хуже |

Правка `.credo.exs` MUST сопровождаться строкой в этой таблице у себя: включённый или
выключенный чек без записанной причины через полгода читается как случайность.

## Схема опций и ратчет

Норма владельца ключей — `deps/core/docs/rules/20-agreements.md`, «Владелец ключей опций»: свои
ключи функции — `@opts_schema`, опции `use`/builder — `Core.Helper.Opts`, опции старта процесса —
схема над `start_link/1`, данные в форме опций — `Core.Options.validate!/3`, чужие ключи — без
схемы. У потребителя она MUST для нового и изменяемого кода: новая функция с `opts`, новый
`__using__`, новый `start_link/1` без схемы — дефект, а не предмет обсуждения.

Существующий код — ратчет: нарушения, принятые на момент включения проверок, перечисляются
`ignore:` в `.credo.exs` и не подавляются комментарием. `ignore:` скрывает только неизменённый
код: правка функции обязывает перевести её на норму и снять запись — это предмет ревью,
изменение проверка не видит.

- `ignore:` — список строк `"path:fun/arity"`, путь — конец пути файла (`lib/…`). Запись без
  нарушения (функции, файла или самого нарушения нет) — отказ проверки: список укорачивается
  вместе с переводом кода, а не копится.
- `# credo:disable-for-next-line`, `-for-lines:N`, `-for-this-file` и `-for-previous-line` для
  `CredoChecks.OptsSchema`, `CredoChecks.UseOpts`, `CredoChecks.StartLinkOpts` и самой
  `CredoChecks.OptsDisable` MUST NOT: комментарий обходит ратчет и не виден в конфиге.
  Существующее подавление этих проверок переводится на `ignore:` или в `DEBT.md`.
- Структурное исключение, которое не чинится, — строка `DEBT.md` приложения с причиной и
  условием снятия (`00-index.md`, «`DEBT.md` приложения»): `ignore:` скрывает нарушение,
  `DEBT.md` объясняет, почему оно остаётся и когда снимается.

Проверяется: `mix credo --strict` — три проверки и устаревшие записи `ignore:`; запрет
подавления — `CredoChecks.OptsDisable`. Решение — ADR-0119.

## Имена

Акронимы в PascalCase-именах модулей и типов MUST писаться заглавными целиком: `ID`, `GUID`,
`UUID`. Форма `*Id` в имени модуля или типа MUST NOT.

- `Id` допустим вне PascalCase: в camelCase-ключах wire — результат `Core.Web.Keys.camelize/1` от
  snake_case (`order_id` → `orderId`) — и в именах источника внешнего контракта (поле
  `externalId` или ключ `id` остаются как есть).
- Чужие модули этим правилом MUST NOT переименовываться: имя зависимости, протокола или
  внешнего словаря остаётся как есть.

```elixir
# плохо — форма *Id в имени модуля и типа
defmodule Order.Id do
  use Core.Prim.UUID,
    name: "Идентификатор заказа",
    version: 4
end

@type t :: %__MODULE__{id: Order.Id.t()}

# хорошо — акронимы в PascalCase пишутся заглавными целиком
defmodule Order.ID do
  use Core.Prim.UUID,
    name: "Идентификатор заказа",
    version: 4
end

@type t :: %__MODULE__{id: Order.ID.t(), owner_id: User.ID.t()}

# хорошо — camelCase-ключ wire и поле внешнего контракта остаются с Id
%{"orderId" => order_id, "externalId" => external_id}
```

## Возврат значения

Значение успеха `Core.Result`, записанное литералом структуры, карты или ключевого списка, либо
многострочным вызовом или цепочкой, MUST возвращаться пайплайном `value |> Result.ok()`;
обёртка `{:ok, value}` вокруг него MUST NOT.

Простые значения — переменная, атом, `nil`, однострочный списочный литерал без ключей, вызов —
остаются в `{:ok, value}`. Разбор (`with`, `case`), `@spec` и `@type` пишут `{:ok, ...}` без
изменений.

```elixir
# плохо — литерал структуры обёрнут в {:ok, ...}
def build(attrs) do
  {:ok,
   %Order{
     id: Order.ID.new(),
     status: :draft,
     items: Enum.map(attrs.items, &to_item/1)
   }}
end

# плохо — многострочная цепочка обёрнута в {:ok, ...}
def build_attrs(attrs) do
  {:ok,
   attrs
   |> Map.take([:status, :items])
   |> Enum.into(%{})}
end

# хорошо — литерал структуры возвращается пайплайном Result.ok()
def build(attrs) do
  %Order{
    id: Order.ID.new(),
    status: :draft,
    items: Enum.map(attrs.items, &to_item/1)
  }
  |> Result.ok()
end

# хорошо — карта и ключевой список возвращаются пайплайном
def summary(%Order{} = order) do
  %{id: order.id, status: order.status}
  |> Result.ok()
end

def build_opts(opts) do
  [status: opts.status, priority: opts.priority]
  |> Result.ok()
end

# хорошо — многострочный вызов или цепочка возвращаются пайплайном
def build_attrs(attrs) do
  attrs
  |> Map.take([:status, :items])
  |> Enum.into(%{})
  |> Result.ok()
end

# хорошо — простые значения остаются в {:ok, ...}
def status(%Order{status: status}), do: {:ok, status}
def mark_draft, do: {:ok, :draft}
def reset, do: {:ok, nil}
def find(id), do: {:ok, lookup(id)}

# хорошо — разбор пишет {:ok, ...} без изменений
def confirm(id, context) do
  with {:ok, order} <- @repo.get(id, context),
       {:ok, order} <- Order.confirm(order) do
    {:ok, order}
  end
end
```

Собранный struct перед возвратом MUST валидироваться пайплайном `value |> Struct.validate()`
(без алиаса — `Core.Struct.validate/1`): проверку `validate:` типа исполняет эта функция, и
возврат собранного struct в обход неё пропускает доменный инвариант. Передача литерала
аргументом `Struct.validate(%Struct{...})` MUST NOT.

```elixir
# плохо — литерал struct передан аргументом validate
def build(attrs) do
  Core.Struct.validate(%Order{id: Order.ID.new(), status: :draft})
end

# хорошо — собранный struct валидируется пайплайном
def build(attrs) do
  %Order{id: Order.ID.new(), status: :draft}
  |> Struct.validate()
end

# хорошо — без алиаса полный путь
%Order{id: Order.ID.new(), status: :draft}
|> Core.Struct.validate()
```

Обёртка `with ... end |> Result.ok()` MUST NOT: провал `with` уже вернул `{:error, reason}`, и
`Result.ok/1` завернёт его в `{:ok, {:error, reason}}`, превратив отказ в успех.

```elixir
# плохо — провал with превращается в {:ok, {:error, reason}}
with {:ok, order} <- @repo.get(id, context),
     {:ok, order} <- Order.confirm(order) do
  {:ok, order}
end
|> Result.ok()

# хорошо — with отдаёт свой результат как есть
with {:ok, order} <- @repo.get(id, context),
     {:ok, order} <- Order.confirm(order) do
  {:ok, order}
end
```

## Алиасы приложения

Общее правило — лист, родитель, `as:` последним средством при конфликте имён —
`deps/core/docs/rules/20-agreements.md`, «Алиасы модулей». Здесь — конвенции приложения.

- Профили Codec — единственное место, где алиас берёт `as:`: `InCodec`, `OutCodec` и
  `PrimInCodec` при наличии профиля. `InCodec` / `OutCodec` — имена фасадов, общие для всего
  кода: листы `Internal` / `External` у фасада и у Prim-профиля совпадают, поэтому профиль
  алиасится через `as:` всегда, а не только при конфликте.

  ```elixir
  alias Project.Codec.Internal, as: InCodec
  alias Project.Codec.External, as: OutCodec
  alias Project.Codec.Prim.Internal, as: PrimInCodec
  ```

  `InCodec` / `OutCodec` — entity-фасады (Prim + плагины); `PrimInCodec` — явный Prim-only.
- Остальной код приложения и тесты MUST использовать прямой алиас листа, алиас
  владельца/родителя или полный путь; `as:` вне Codec MUST NOT. Конфликт имён разводится
  алиасом **родителя** или владельца, а не переименованием через `as:`:

  ```elixir
  # плохо — переименование через as: вне профиля Codec
  alias Core.Outbox.Supervisor, as: OutboxSupervisor

  # хорошо — алиас родителя
  alias Core.Outbox

  {Outbox.Supervisor, opts}

  # хорошо — полный путь
  {Core.Outbox.Supervisor, opts}
  ```

- Правило действует и на тесты. Проверяет его штатная `Readability.AliasAs` с `ignore:`
  профилей Codec приложения; собственный линтер MUST NOT заводиться («Настройки Credo»).
- Примитивы владельца из `<owner>/__prims__.ex` MUST адресуроваться через модуль владельца:
  `alias Project.Domain.<BC>.<Aggregate>` → `<Aggregate>.<Prim>`, в модуле владельца —
  `alias __MODULE__`; прямой alias на примитив MUST NOT, значение без владельца (`<BC>.Values.*`)
  алиасится листом (`11-domain.md`, «Prim и Enum»).
- Репозиторий агрегата (`<Aggregate>.Repo`) и каноническая схема MUST адресоваться через алиас
  **агрегата**: `alias Project.Domain.<BC>.<Aggregate>` → `<Aggregate>.Schema` и
  `<Aggregate>.Repo.Pg`. Отдельный `alias …<Aggregate>.Repo` — MUST NOT: короткое имя `Repo` в том
  же файле почти всегда занято `Core.Repo` (`use Repo.Pg`), и такой алиас молча его перебивает
  (`13-repos.md`).
- `Project.Infra.DAO` — единственный `Ecto.Repo`; обращаться к нему из web-слоя MUST NOT — ссылку
  держит ревью (`10-architecture.md`, «Публичность модулей и границы контекстов»).
- `Core.Config` требует `require Config` рядом с алиасом: `repo!/1` — макрос.
- Типовые конфликты приложения и их разрешение MUST быть выписаны таблицей в локальном своде:
  одноимённые агрегаты двух контекстов, общие схемы против ресурсных,
  `Errors` агрегата, одноимённые модули библиотеки и домена.

## Термины

Язык предметной области задаёт `CONTEXT.md` в корне репозитория: канонический термин на каждое
понятие и синонимы, которых текст избегает.

- Термин глоссария MUST употребляться как есть — в `@moduledoc`, сводах, сообщениях об ошибках,
  выводе команд и логах; синоним вместо него — дефект текста наравне с опечаткой.
- Понятие, которого в глоссарии нет, MUST попадать туда вместе с кодом, который его вводит:
  иначе имя расходится по файлам раньше, чем его кто-либо согласует.

Разделение глоссария и свода — `deps/core/docs/rules/00-index.md`, «Как пользоваться».

## Логи подсистем

Формат сообщения нормирует свод библиотеки (`"<контекст>: key=#{value} …"`). Приложение
уточняет две вещи: контекст — **подсистема**, ключи — латиницей в snake_case, теми же именами,
что у полей в коде.

```elixir
# плохо — контекст не назван подсистемой, ключи на русском
Logger.info("Выгрузка применена: версия=#{version} пропущено=#{skipped}")

# хорошо
Logger.info("Импорт: выгрузка применена: version_id=#{version} skipped=#{skipped}")
```

Вывод команд оператора под это правило не подпадает: он читается человеком целиком, а не
грепается по ключам.

## Ссылки на другие проекты

Код, комментарии, `@moduledoc` / `@doc`, документация, своды, сообщения коммитов и логов
MUST NOT ссылаться на **чужие** проекты и репозитории — ни именем, ни namespace, ни намёком
(«зеркало X», «портировать в Y», «сделано как в Z»).

Чужой — тот, что не входит в этот же продукт. Компоненты одного продукта, разнесённые по
репозиториям (`project_back`, `project_front`, `project_proxy`, `project_docs`), друг другу не
чужие: ссылка на компонент-сосед MAY — его именем, его namespace и путём внутри него.

Перечень компонентов MUST лежать в `CONTEXT.md` в корне репозитория, рядом с глоссарием: имя
компонента, зона ответственности, репозиторий. Компонент, которого в перечне нет, для этого
репозитория чужой; попадает он туда по тому же правилу, что и термин, — вместе с кодом или
документом, который на него ссылается.

```markdown
<!-- плохо — чужой проект: ни проверить, ни поддержать изнутри репозитория -->
Схема тега повторяет `acme/billing`.

<!-- хорошо — компонент из перечня `CONTEXT.md` -->
Схема тега — контракт с `project_front`: новый тег выкладывается вместе с ним.
```

Разрешены ссылки на **библиотеки** и внешние спецификации: hex-зависимости, их документация,
протоколы и стандарты; сюда же относится свод библиотеки `:core`, которая подключена
зависимостью и лежит в `deps/`.

Почему: репозиторий обязан читаться самодостаточно. Ссылку на чужой проект нельзя ни
проверить, ни поддерживать изнутри этого репозитория — она молча устаревает и утекает во
внешние артефакты (спецификация API, логи, релиз). Компонент-сосед этим не страдает: перечень
в `CONTEXT.md` называет его и его зону, а контракт между компонентами продукта — предмет
самого продукта, а не внешнее знание.

Обоснование решения формулируется по существу, без указания источника: «compile-time
валидация в макросах ловит опечатки в опциях» вместо «так сделано в X»; источник не называется
и тогда, когда это компонент-сосед.

## Инструменты агента

Tidewave — MCP-сервер внутри dev-узла: агент выполняет в нём код (`project_eval`) и SQL
(`execute_sql_query`) и читает логи (`get_logs`). Подключать его MAY; подключённый — только так:

- Зависимость MUST объявляться `only: :dev`: в test и в релиз пакет не попадает, а документация
  пакета запрещает включать его в prod. `only:` шире `:dev` — MUST NOT.
- Плаг MUST стоять в `ProjectWeb.Endpoint` под `if Code.ensure_loaded?(Tidewave)`, прямо над блоком
  `if code_reloading?`. README пакета ставит условие `Mix.env() == :dev`; условие по наличию
  зависимости оставляет список окружений одному `only:` в `mix.exs`, без второго в эндпоинте.
  Безусловный `plug Tidewave` — MUST NOT. После `Plug.Parsers` или `Phoenix.LiveReloader` плаг
  падает на первом запросе.
- Только localhost: `allow_remote_access: true` MUST NOT. Tidewave выполняет код с правами
  разработчика и на запрос не с loopback отвечает 403: dev-узел в контейнере агенту недоступен.

`.mcp.json`, хуки агента и порядок, в котором dev-узел поднимается до сессии агента, ярус не
нормирует: это решение приложения, его дом — `AGENTS.md` и локальный свод.

```elixir
# плохо — безусловный плаг с удалённым доступом: без зависимости сборка падает, с ней код
# выполняет любой, кто дошёл до порта
plug Tidewave, allow_remote_access: true

# хорошо — mix.exs
{:tidewave, "~> 0.9", only: :dev}

# хорошо — lib/project_web/endpoint.ex
if Code.ensure_loaded?(Tidewave) do
  plug Tidewave
end

if code_reloading? do
  plug Phoenix.CodeReloader
end
```

## Связанные правила

- Архитектура и слои — `10-architecture.md`
- Ошибки и чувствительные данные — `12-errors.md`
- Репозитории — `13-repos.md`
- Кеширование — `16-caching.md`
- Тесты и ратчеты — `19-testing.md`
- Метрики и алерты, служебные эндпоинты — `21-observability.md`
