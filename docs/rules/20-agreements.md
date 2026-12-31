# Соглашения

- **Область.** Весь код библиотеки и потребителя: оформление модуля, именование, `@spec` / `@doc`,
  guards, алиасы, логирование, стиль.
- **Читать перед.** Любой правкой кода — это базовый файл свода; отдельно — перед новым модулем,
  публичной функцией, логом, алиасом и выбором safe / bang.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

Правила действуют на весь код; сила каждого задана его модальностью.

## Linters & Formatters

Запускай `make` для проверки корректности кода, сразу после внесения изменений. При обнаружении
ошибок сразу их исправь.

Состав пайплайна: в библиотеке — `AGENTS.md`, «Команды»; у потребителя —
`deps/core/docs/rules/app/20-agreements.md`, «Пайплайн проверок».

Физическая строка исходника ≤ 120 символов (Credo `Readability.MaxLineLength`). `mix format`
строковые литералы не переносит — длинный `"..."` разбивать вручную (см. «Логирование»).

## Шапка модуля

Порядок частей: `@shortdoc` → `@moduledoc` → `@behaviour` → `import` → `alias` → `require`.
Проверяется `Credo.Check.Readability.StrictModuleLayout`.

Свободно расположены (в `ignore` проверки) — потому что их место диктует не стиль, а компилятор:

| Часть | Почему плавает |
|---|---|
| `use` | это DSL на алиасах (`use Repo.Pg.Schema, entity: Agg, id: Agg.ID`), а `use Repo.Pg.Schema` обязан идти **после** блока `schema` — иначе нет `defstruct` (`13-repos.md`) |
| module attribute | опции `use` часто ссылаются на атрибут (`use Es.Event.Codec, tags: @tag_by_mod`) |
| вложенный `defmodule` | Prim-модуль MAY объявляться внутри агрегата (`11-domain.md`) |
| `defstruct`, `@type` / `@typep` / `@opaque` / `@callback` | следуют за своим `use` / `schema` |

Следствия:

- `require Error` идёт **после** блока `alias` (иначе короткое имя ещё не объявлено);
- `import ... only:` — до `alias`, поэтому в `import` и `@behaviour` пишется **полный** путь
  модуля (`import Core.Version, only: [is_version: 1]`, `@behaviour Core.Validator`),
  а не короткое имя из алиаса, объявленного ниже;
- `alias` внутри группы — по алфавиту (`Credo.Check.Readability.AliasOrder`).

## Атомы из внешних данных

`String.to_atom/1`, `List.to_atom/1`, `Module.concat/1,2` на сыром вводе из HTTP, MQ или БД
(`11-domain.md`, «Сырое и доменное значение») — запрещены: таблица атомов не собирается
сборщиком мусора, и произвольный ввод роняет VM.

- Разбор внешнего значения в атом — `String.to_existing_atom/1` либо `Enum.cast/1`
  (`Core.Enum` — закрытое множество).
- Compile-time вычисление имени модуля в макросе — допустимо, с `# credo:disable-for-...`
  и комментарием, почему `safe_concat` непригоден.

Проверяется `Credo.Check.Warning.UnsafeToAtom` (`test/` исключён).

## Экспорт модуля

В коде библиотеки (`lib/`, `test/`) экспорт модуля проверяется
`Core.Helper.Module.exports?/3`.
`function_exported?/3` и `:erlang.function_exported/3` — MUST NOT, в том числе за
`Code.ensure_loaded?/1`.

Почему: обе отвечают только про загруженный код. Mix в dev и test грузит модули лениво, и ещё не
загруженный модуль для них пуст: проверка молча его пропускает, а итог зависит от порядка тестов.
В релизе модули загружены на старте, и там ошибки не видно. `exports?/3` модуль грузит, а при
сборке ждёт его компиляции, поэтому один вызов верен и в макросе, и в рантайме. Отдельной формы
для «модуль уже загружен» нет: различать два случая на ревью и есть то, что не срабатывало.

```elixir
# плохо — не загруженный модуль выпадает из сверки
for module <- modules, function_exported?(module, :__es_type__, 0), do: module

# хорошо
for module <- modules, Helper.Module.exports?(module, :__es_type__, 0), do: module
```

Проверяется: `mix credo --strict` (`CredoChecks.FunctionExported`, `scripts/credo_checks.exs`).

## Логирование (`Logger`)

| Уровень | Когда |
|---|---|
| `debug` | Штатный успешный путь: per-item и per-batch циклы (создание, отправка, актуализация, notify, enqueue, poller summary). Нужен для разбора, не для prod-потока (`:info` в prod). |
| `info` | Редкое: старт/стоп OTP, периодическая maintenance с ненулевым эффектом. |
| `warning` / `error` | Аномалии: провалы шага, retry, сбои persist, невалидный ввод на границе. |

Не логировать штатный per-item/per-batch на `info`. Тексты и наличие сообщений не убирать «для
тишины» — понижать уровень. Phoenix request-логи (`Plug.Telemetry`) — вне этой политики.

Повтор команды после отказа записи (`Core.Es.Transact`) — штатная конкурентная запись, а не
аномалия: `debug` на каждый повтор; исчерпание предела повторов — `warning`.

Проверяется: `test/core/es/transact_test.exs`; через процесс агрегата —
`test/core/es/aggregate/process_test.exs`, describe «повтор после отказа записи».

Формат сообщения: `"<контекст>: key=#{value} …"`.

Литерал `Logger.*` длиннее 120 символов — конкатенация `<>` по границе пробела перед следующим
`key=`. Текст лога не менять. Не heredoc, не `\`-продолжение строки (`mix format` склеит в одну), не
metadata вместо `key=`, не `# credo:disable-for-*` ради длины.

```elixir
Logger.debug(
  "агрегат создан: id=#{InCodec.dump(aggregate.id)} kind=#{aggregate.kind} " <>
    "owner_id=#{InCodec.dump(aggregate.owner_id)} created_by=#{InCodec.dump(aggregate.created_by)}"
)
```

`IO.puts` вместо `Logger` — MUST NOT: вывод мимо `Logger` теряет уровень, metadata и
`trace_id`. Вывод точки входа оператора (mix-таска) — не лог, а ответ оператору:
`Mix.shell().info/1`. Задача релиза (`ProjectApp.Release.*`, `bin/project eval`) Mix не видит: её
ответ оператору — `IO.puts`, исключение `Credo` — на её файлы. Так же и скрипт библиотеки
`scripts/*.exs`: его запускает `elixir`, без Mix-проекта.

Проверяется: `mix credo --strict` (`Credo.Check.Refactor.IoPuts`, исключены `test/`, `scripts/`
и модули релиза — `lib/core/release.ex`, `lib/core/outbox/release.ex`,
`lib/core/mq/dlq/release.ex`).

## Разделение изменения и чтения (CQS)

Изменение и чтение разделяются: функция SHOULD делать что-то одно:

- Либо читать данные и возвращать их (читающая функция)
- Либо изменять данные и ничего не возвращать (изменяющая функция) — в Elixir: `:ok` / `{:ok, _}`
  только как сигнал успеха, не как «результат чтения»

Также требуется, чтобы из читающей функции вызывались лишь читающие. Изменяющая функция может
вызывать и изменяющие, и читающие. Таким образом по сигнатуре функции можно понять, что она
выполняет и что от неё ожидать.

Возвраты usecases — `deps/core/docs/rules/app/10-architecture.md`, «Usecases».

Внутри `Transact.run` допустимы только запросы через `DAO`, постановка фоновой задачи и уничтожение
ключа субъекта `Core.Es.Personal.destroy_key/3` (`23-personal-data.md`). HTTP, publish в брокер,
кеш, `sleep`, ожидание проекции (`Projection.awaited/3`, `awaited/4`, `await/3`) и
команда процесса агрегата `Agg.Process.execute` — MUST NOT: незакоммиченную запись проекция не
увидит вовсе, а команда идёт своей транзакцией, и откат её попытки отменил бы внешнюю. Таблица
допустимого, её обоснование и куда выносить побочный эффект —
`deps/core/docs/rules/app/10-architecture.md`, «Что можно внутри `Transact.run`».

Проверяется для ожидания проекции и команды процесса агрегата: `ArgumentError` в
`Projection.awaited/3` (и `Projection.await/3`) и `Agg.Process.execute` внутри транзакции.

Изменяющая функция не возвращает **состояние**, но MAY вернуть **результат собственного
выполнения** — информацию, порождённую самой записью и недоступную иначе:

- `Repo` `insert`/`update`/`save` → `{:ok, entity}`: агрегат в состоянии после записи (у агрегата
  с событиями — с очищенными `events`), то есть значение, от которого мутируют дальше;
- `Repo.Pg.insert_many/4` → число записанных строк: при `on_conflict: :nothing` это единственный
  сигнал о пропущенных дублях;
- команда event-sourced агрегата → `{:ok, {:accepted, id, version}}`: версия после записи вместе
  с его id; команда-создание → `{:ok, id}` — идентификатор созданного агрегата
  (`deps/core/docs/rules/app/10-architecture.md`, «Usecases»).

Изменяющий usecase event-sourced агрегата с `wait:` MAY вернуть представление read-модели —
`{:ok, {:projected, view}}`, прочитанное после commit, вне транзакции записи: проекция — непубличная
роль контекста, и дождаться её, чтобы прочитать запись, может только сам usecase. Особого
имени такой usecase не требует: исключение задано здесь, а возврат представления виден по тегу
`:projected` (`22-projections.md`, «Read-after-write»;
`deps/core/docs/rules/app/10-architecture.md`, «Usecases»).

В случае необходимости нарушить этот принцип необходимо дать имя функции, явно говорящее об этом
(например `get_or_create_*`).

## Load/save агрегата — в одной функции

Чтение агрегата через репозиторий (`get` / `get!` / `get_by_*` / `find_many` / `get_many` /
`list_*`, у event-sourced агрегата — `get_decision`) и его запись (`insert` / `update` / `save` /
`delete`, у event-sourced агрегата — `append`) MUST находиться в теле одной функции — вместе с
`Transact.run`, охватывающим обе операции (`@transact` — аннотация того же охвата, `13-repos.md`,
«Аннотация `@transact`»).

- Мутации домена, разбор результата чтения и логирование выносить в чистые helper'ы без
  repo-вызовов.
- Batch: пачку перечитывает та же функция, которая сохраняет (`find_many` +
  `Result.traverse(list, &@repo.save(&1, context))`); верхний уровень передаёт вниз идентификаторы,
  а не загруженные агрегаты.
- Чтение без последующей записи (читающие usecases, history, чтение соседнего агрегата — например
  при проверке доступа) правилом не ограничено.
- Выборка кандидатов изменяющего фонового прогона через ReadRepo — не load агрегата; её условия —
  `13-repos.md`, «Read (`<Aggregate>.ReadRepo`)».

```elixir
# плохо — load в одной функции, save в другой
defp load(owner_id, version, context) do
  with {:ok, current} <- @repo.get_by_owner_id(owner_id, context),
       do: @repo.get(current.id, version, context)
end

# хорошо — получить → обработать → сохранить в одном теле
Transact.run(DAO, fn ->
  with {:ok, settings} <- @repo.get_by_owner_id(owner_id, version, context),
       {:ok, settings} <- apply_attrs(settings, owner_id, attrs),
       {:ok, _saved} <- @repo.save(settings, context) do
    :ok
  end
end)

# batch — та же функция перечитывает пачку и сохраняет её
Transact.run(DAO, fn ->
  with {:ok, entities} <- @repo.find_many(pairs(ids), context),
       {:ok, mutated} <- Result.traverse(entities, mutate),
       {:ok, _saved} <- Result.traverse(mutated, &@repo.save(&1, context)) do
    :ok
  end
end)

# event-sourced — получить и решить → записать события; следующая команда той же функции
# идёт от состояния из execute/2 без повторного чтения; транзакцию открывает Core.Es.Transact
Core.Es.Transact.run(fn ->
  with {:ok, {events, _account}} <-
         @repo.get_decision(id, version, context, &Account.execute(&1, command)),
       do: @repo.append(events, context)
end)
```

Резолв alternate key (`owner_id` → агрегат) отдельным чтением перед `get(id, version)` — тот же
разнос load/save, только внутри чтения: два SELECT ради одной проверки `version`. Поэтому
кастомный `get_by_*` проверяет `version` сам (`13-repos.md`, «Write (`<Aggregate>.Repo`)»).

Почему: `Repo.Sc` фиксирует эталон по первому чтению, а `Version` проверяется на записи. Разнесённые
load/save дают запись по устаревшей копии, немой пропуск `update`
(`Sc.find(context, Entity, id) == entity`) и невидимую в одном месте границу транзакции.

## Context — субъект первым, окружение последним

Аргументы читаются по принципу: субъект первым, окружение (ambient) последним. `%Context{}` —
окружение, поэтому у функций, которые его принимают, context MUST быть последним из данных: за ним
MAY стоять только колбэк и `opts \\ []`, ровно в таком порядке — `…, context, fun, opts \\ []`.

Когда контекст и есть субъект — `Core.Context`, `Context.Accessor` и производные вроде
`User.Current`, `Repo.Sc` — он первый и MAY быть единственным.

Колбэк идёт сразу за контекстом: он читается как продолжение вызова, а `fn ... end` в середине
списка прячет остальные аргументы за своим многострочным телом. `opts \\ []` замыкает сигнатуру —
аргумент со значением по умолчанию перед обязательным дал бы две арности с разным хвостом. Отсюда
компромисс `context, fun, opts \\ []`: он держится ради `opts \\ []`, а не ради самого колбэка.

`Core.Bind` с `_` — штатный обход порядка: `Transact.run(DAO, _, timeout: :infinity)` («Вложенные
колбэки: `bind`»).

```elixir
# плохо — колбэк в середине, хвост вызова не виден за телом функции
with_lock(id, fn -> ... end, context, opts)

# хорошо — так же устроен `Core.DAO.Transact.run/3`
with_lock(id, context, fn -> ... end, opts)

# хорошо — контекст и есть субъект: он первый и единственный
Context.put(context, :trace_id, trace_id)
Repo.Sc.find(context, Entity, id)
```

## Наименование читающих функций: `find` / `get` / `get!`

| Имя | Возврат | Исключения |
|---|---|---|
| `find` | `T \| nil` | Допускается; SHOULD предпочитать `get` |
| `get` | `Result.t(T, reason)` | Не поднимать; ошибка — в `{:error, _}` |
| `get!` | `T` | При отсутствии/ошибке — `raise` |

Контракты repo-методов (`get`/`get!`/`list`/`page`/…) — см. `13-repos.md`.

```elixir
@spec find(Prim.t() | nil) :: term() | nil

def find(nil), do: nil
def find(%Prim{value: value}), do: value

@spec get(Prim.t() | nil) :: Result.t()

def get(prim) do
  case find(prim) do
    nil ->
      {:error,
       Error.domain(code: :no_value, ns: :prim, message: "Значение не найдено", detail: prim)}

    value ->
      {:ok, value}
  end
end

@spec get!(Prim.t() | nil) :: term()

def get!(prim) do
  case get(prim) do
    {:ok, value} -> value
    {:error, error} -> raise Exc, error
  end
end
```

## Паттерн-матчинг и арность

- Тип и форму аргументов SHOULD проверять pattern matching'ом в заголовке функции (или
  `case` / `with`), а не через `is_*` / `if` без необходимости.
- Составные общие guards — в `Core.Guard`; подключать через `import` (не `alias`). Не оборачивать
  тривиальные Kernel `is_*`.
  - Prim / struct: `is/2`, `is_opt/2` (`defguard`); обязательный Prim в head по умолчанию —
    `%Mod{}`.
  - Enum: `is_enum/2`, `in_enum/3` (макросы; subset сразу в `when`, без `@attr`; enum-модуль
    подтягивается через `ensure_compiled`). Enum собственного агрегата отдельным файлом MAY
    стоять в guard самого агрегата; имя enum MUST — через `alias` или полное: короткое имя без
    `alias` — несуществующий корневой модуль, и сборка падает `CompileError` (в проекте обычно
    `:unavailable`, а не `:nofile`).
  - Пример: `when is(id, User.ID) and is_opt(at, CreatedAt) and is_enum(status, Status)`.
- Доменные guards типа вне Guard — у источника типа (например `Version.is_version/1` для
  `t() | :current`).

## Identity-клаузы

Identity-клауза возвращает вход, не меняя его форму: `{:error, _} = error -> error` (pass-through).
В рукописном коде pass-through SHOULD возвращать связанный терм; реконструкция
(`{:error, reason} -> {:error, reason}`) MAY оставаться только там, где меняет форму результата:
оборачивает, нормализует или отбрасывает поля.

В генерируемом коде (`quote`) связка SHOULD; реконструкция MAY — только при смене формы результата.
С Elixir 1.21 связка сохраняет форму результата; на 1.20 точность вывода временно ниже — принятая
цена (ADR-0014, `docs/adr/0014-consumer-type-safety-by-inference.md`).

`case`, все клаузы которого возвращают вход, SHOULD быть удалён: вместо него — сам вызов.

```elixir
# плохо — обе клаузы пересобирают тот же тапл
case Repo.get(id, context) do
  {:ok, entity} -> {:ok, entity}
  {:error, reason} -> {:error, reason}
end

# хорошо — pass-through возвращает связанный терм
case Repo.get(id, context) do
  {:ok, _} = ok -> ok
  {:error, _} = error -> error
end

# хорошо — все клаузы identity: `case` удалён, остался вызов
Repo.get(id, context)
```

```elixir
# хорошо — связка в генерируемой клаузе
quote generated: true do
  case Core.Es.Aggregate.apply_decision(__MODULE__, state, command, decide(command, state)) do
    {:ok, {events, %__MODULE__{} = executed}} when is_list(events) -> {:ok, {events, executed}}
    {:error, _} = error -> error
  end
end
```

Проверяется: `make consumer-check` (`fixtures/consumer`) — форма результата генерируемого кода
(типы), а не синтаксис связки.

## Документация

Документация — часть контракта: публичная поверхность MUST быть описана, а блок атрибутов функции
имеет фиксированный порядок. Док пишется по-русски, термины — по `CONTEXT.md`, код — в backticks,
первая строка — summary в одно предложение. Ссылки — `Module.fun/2`, `t:Type.t/0`, `c:callback/1`.

### Порядок блока

Блок описания функции: `@doc`/`@doc false` → `@deprecated` → `@since` → `@impl` → `@spec`.
Между `@spec` и первой клаузой MUST стоять ровно одна пустая строка: spec — контракт, клауза —
реализация. Блок без `@spec` MUST прилипать к первой клаузе. Внутри блока MUST NOT быть пустых
строк.

`@impl` MUST NOT опускаться ниже пустой строки. При наличии `@spec` он стоит выше spec и не
прилипает к клаузам; без spec — `@doc` → `@impl` → `def`, прилипание принято. Несколько клауз —
`@impl` один раз; пустая строка — после `@spec`. `defdelegate` колбэка — тот же порядок.

```elixir
# плохо — `@impl` ниже пустой строки, между ним и клаузами
@doc "Обработать вызов."
@spec handle_call(term(), GenServer.from(), term()) :: {:reply, term(), term()}

@impl true
def handle_call(:get, _from, state), do: {:reply, state, state}

# хорошо — `@impl` в блоке, пустая строка после spec
@doc "Обработать вызов."
@impl true
@spec handle_call(term(), GenServer.from(), term()) :: {:reply, term(), term()}

def handle_call(:get, _from, state), do: {:reply, state, state}
def handle_call({:put, value}, _from, _state), do: {:reply, :ok, value}

# хорошо — без spec блок прилипает, сколько бы клауз ни было
@doc "Разобрать вход."
@impl true
def parse({:ok, data}), do: data
def parse({:error, _reason}), do: nil

# хорошо — spec есть и у короткой функции: строка обязательна
@spec count(t()) :: non_neg_integer()

def count(%__MODULE__{} = agg), do: length(agg.items)
```

Проверяется: `make layout-check` (`scripts/layout_lint.exs`) — порядок и пустая строка.

### `@impl`

`@impl` MUST стоять на каждой реализации колбэка. `@impl true` — когда behaviour один;
`@impl Behaviour` — когда их несколько или колбэк неоднозначен.

`@spec` и `@doc` у реализации MAY отсутствовать: контракт задаёт `@callback`. Реализация MAY нести
короткую заметку в `@doc`, внутренняя — `@doc false`; источником описания для `@impl` остаётся
`@callback`, а не `@doc` функции.

```elixir
# плохо — реализация колбэка без `@impl`
def handle_call(:get, _from, state), do: {:reply, state, state}

# хорошо — behaviour один
@impl true
def handle_call(:get, _from, state), do: {:reply, state, state}

# хорошо — колбэков несколько, реализация называет behaviour
@impl GenServer
def handle_call(:get, _from, state), do: {:reply, state, state}
```

### `@doc` и `@moduledoc`

- API-модуль MUST иметь настоящий `@moduledoc`; API-функции — настоящий `@doc`.
- Внутренние публичные функции — `@doc false`.
- Internal-модуль (`@moduledoc false`) — `@doc false` или без доков; `false` MUST быть осознанным
  маркером, а не забывчивостью.

`Core.Enum` — строже: в `@moduledoc` MUST быть таблица с описанием **каждого** значения
(`11-domain.md`, «Описание значений в `@moduledoc`»).

```elixir
# плохо — API-модуль без `@moduledoc`, публичная функция без дока
defmodule Project.Orders do
  def add(a, b), do: a + b
end

# хорошо — настоящий `@moduledoc`; API-функция с доком, внутренняя — `@doc false`
defmodule Project.Orders do
  @moduledoc "Заказы: сложение позиций."

  @doc "Сложить две позиции."
  def add(a, b), do: a + b

  @doc false
  def normalize(order), do: order
end
```

### Типы и колбэки

Публичные `@type`/`@opaque` MUST иметь `@typedoc`; `@typep` требования не имеет. `@callback` MUST
иметь `@doc`. Док стоит впритык к объявлению, без пустой строки; на объявления правило пустой
строки не распространяется.

```elixir
# плохо — публичный тип и колбэк без доков
@type t :: %__MODULE__{}
@callback handle(term()) :: term()

# хорошо — `@typedoc` у типа, `@doc` у колбэка, впритык
@typedoc "Заказ."
@type t :: %__MODULE__{}

@doc "Обработать вход."
@callback handle(term()) :: term()
```

### Примеры

Пример с `iex>` MUST быть покрыт `doctest` модуля; остальные примеры MUST идти в блоке с языком
`text` — они не исполняются.

````elixir
# плохо — `iex>` без `doctest`: пример ни разу не исполнялся
defmodule Core.Counter do
  @doc """
      iex> Core.Counter.inc(1)
      2
  """
  def inc(value), do: value + 1
end

# хорошо — исполняемый пример покрыт `doctest` модуля
defmodule Core.CounterTest do
  use ExUnit.Case,
    async: true

  doctest Core.Counter
end

# хорошо — неисполняемый пример идёт в блоке `text`
@doc """
```text
{:ok, value} = Core.Result.ok(value)
```
"""
def same(value), do: value
````

### `@shortdoc`, `@deprecated`, `@since`

- `@shortdoc` MUST стоять у каждой Mix task в `lib/mix/tasks/**`.
- `@deprecated` MUST стоять при снятии публичного API: с заменой и доком, иначе миграция
  невозможна.
- `@since` MAY, в блоке описания после `@deprecated`.

Проверяется: `mix credo --strict` (`CredoChecks.Shortdoc`, Mix tasks) — `@shortdoc`.

## Спецификации типов

Покрытие спек: `def` — MUST, `@impl` — MAY отсутствовать (контракт — `@callback`), `defmacro` и
`defdelegate` — SHOULD, `defguard` — нет. `@spec` реализации MUST NOT сужать `@callback`: спека
либо повторяет контракт, либо опускается. `any()` и чрезмерно широкий `term()` — SHOULD NOT.

Роль `@spec`: в первую очередь документация сигнатуры, во вторую — Dialyzer. Домен допустимых
аргументов на этапе компиляции задают **clauses** / `when` (см. «Домен функции…»), не `@spec`.

Исключение — функция, часть клауз которой генерирует сборка: `dump/2` / `load/3` плагина с
`fields:`. Спека ручной клаузы стала бы контрактом и сгенерированных, поэтому `@spec` там MUST NOT —
контракт задаёт `@callback` behaviour (`11-domain.md`, «Плагин по полям»).

Проверяется: `CompileError` сборки плагина.

Исключение — экшены контроллера: их контракт описывает `operation/2`
(`deps/core/docs/rules/app/15-web-api.md`, «Controller»).

### Форма результата

Результат в `@spec`, `@callback` и `@type` MUST записываться типами `Core.Result`, а не таплом
прописью: имя формы одно на библиотеку, а параметр называет причину. Формы и когда какая —
`11-domain.md`, «Result / Option»; решение — ADR-0070.

- Параметр, совпадающий с умолчанием, MUST NOT: `Result.t(a)`, а не `Result.t(a, Error.t())`;
  `Result.t()`, а не `Result.t(term())`; `Result.unit()`, а не `Result.unit(Error.t())`.
- Несколько причин — объединение в параметре: `Result.unit(:locked | Error.t())`.
- В `quote` — полный путь `Core.Result.t(…)`, как и у прочих модулей генерируемого кода.
- Форма с третьим вариантом (`{:skip, _}` у `Core.PubSub.handler_result`) и объединение unit с
  valued (`Core.DAO.Savepoint.result`) MAY оставаться таплом: через типы она длиннее и читается
  хуже. Конструктор одного варианта (`@spec error(a) :: {:error, a}`) — не результат.
- `a | nil` через `Option.t(a)` — не требуется.

```elixir
# плохо — форма переписана прописью
@spec get(ID.t(), Context.t()) :: {:ok, Agg.t()} | {:error, Error.t()}
@callback put(t(), Message.t()) :: :ok | {:error, Error.t()}
@type result :: :ok | {:error, {code(), detail()}}

# хорошо
@spec get(ID.t(), Context.t()) :: Result.t(Agg.t())
@callback put(t(), Message.t()) :: Result.unit()
@type result :: Result.unit({code(), detail()})
```

Проверяется: `make spec-check` (`scripts/spec_lint.exs`).

## Домен функции и инференс типов (Elixir 1.20+)

Система типов Elixir выводит допустимый домен аргументов из **clauses** (pattern matching / guards).
Лишняя clause, которая принимает «невалидный» вход и делает `raise`, расширяет домен и **скрывает**
ошибку от компилятора: вызов выглядит допустимым.

Длинный заголовок `def` / `when` допустим и предпочтителен перед упрощением ради короткой `@spec`.

Правила:

- Не добавлять catch-all / defensive-clauses «на всякий случай» с `raise ArgumentError` (и
  аналогами), если по контракту аргумент недопустим. Пусть неверный вызов даст `FunctionClauseError`
  на runtime, а при известном типе — предупреждение на compile time.
- Допустимый ввод описывать clauses и `@spec`/`@type`; недопустимый — **не** перечислять в
  заголовках функции.
- Исключение: явная обработка доменной/прикладной ошибки через `{:error, _}` или документированный
  `raise` на границе (`get!` / `unwrap!` при ожидаемом error-варианте контракта), а не
  «подстраховка» от неверного типа входа.

```elixir
# плохо — недопустимый вход в домене; инференс не ругается на вызов
def parse(:invalid, _opts), do: raise ArgumentError, "invalid"
def parse({:ok, data}, opts), do: do_parse(data, opts)

# хорошо — домен только допустимых форм; иное → FunctionClauseError / type warning
def parse({:ok, data}, opts), do: do_parse(data, opts)
```

### Генерируемые функции

Функция, которую макрос `Core` генерирует у потребителя, — граница типов: вызов через
модуль-переменную и функция `Core`, вызванная при его же сборке, дают компилятору `dynamic()`.
Почему граница стоит здесь — ADR-0014 (`docs/adr/0014-consumer-type-safety-by-inference.md`).

- Голова MUST закрывать struct паттерном (`%__MODULE__{}`, `%unquote(id){}`), а не `is_struct/2`:
  guard даёт открытую map, и опечатка в поле не ловится.
- Результат из библиотеки MUST сужаться паттерном в той же функции, код сужения — в
  `quote generated: true`: у части потребителей одна из clauses недостижима, и без разметки
  компилятор предупреждает в их сборке.
- Pass-through-клауза — «Identity-клаузы»: связка SHOULD; реконструкция MAY только при смене
  формы результата.
- Bang-функция MUST делать `raise Core.Exc` сама, а не через `Core.Result.unwrap!/1`: результат
  `unwrap!` при сборке `Core` — `dynamic()`.

```elixir
# плохо — открытая голова, результат библиотеки без формы
quote do
  def execute(state, command) when is_struct(state, __MODULE__) and is_struct(command),
    do: Core.Es.Aggregate.execute(__MODULE__, state, command)
end

# хорошо
quote generated: true do
  def execute(%__MODULE__{} = state, command) when is_struct(command) do
    case Core.Es.Aggregate.apply_decision(__MODULE__, state, command, decide(command, state)) do
      {:ok, {events, %__MODULE__{} = executed}} when is_list(events) -> {:ok, {events, executed}}
      {:error, _} = error -> error
    end
  end
end
```

Проверяется: `make consumer-check` — предупреждения фикстуры-потребителя `fixtures/consumer`.

## Сборка struct

При конструировании с полями даты и пользователя (`created_at`, `created_by`, `at`, `by`, ...)
всегда указывать их последними. Сначала дата, затем пользователь (`at`, `by`). Если требуется
несколько таких пар — порядок: создание, обновление, удаление, т.е. `created_at`, `created_by`,
`updated_at`, `updated_by`, `deleted_at`, `deleted_by`.

## Алиасы модулей

Лист MAY алиаситься напрямую — короткое имя стоит рядом с вызовом и читается как имя операции:
`alias Core.DAO.Transact` → `Transact.warn_in_transaction(...)`.

Условие одно: короткое имя MUST быть свободно в этом файле. Занято модулем стандартной
библиотеки, зависимости или другим алиасом — leaf-алиас MUST NOT, конфликт разрешается алиасом
**родителя** и вызовом `Parent.Leaf.fun(...)`. Разводить конфликт через `as:` — SHOULD NOT:
переименование прячет настоящее имя модуля, а родитель его показывает.

```elixir
# плохо — `as:` вместо родителя
alias Core.Helper.Opts, as: UseOpts
UseOpts.validate!(...)

# хорошо — имя свободно, лист алиасится напрямую
alias Core.DAO.Transact
Transact.warn_in_transaction("публикация пачки в stream")

# хорошо — `String` занят стандартной библиотекой, поэтому через родителя
alias Core.Prim
Prim.String.new(value)
```

Типовые пространства, где лист напрямую не алиасится:

| Пространство | Лист | Что занимает имя |
|---|---|---|
| `Core.Prim`, `Core.Validator` | `String`, `Integer`, `Date`, `DateTime`, `Decimal` | одноимённые модули Elixir и `decimal` |
| `Core.Repo` | `Pg`, `Sc` | рядом нужен сам `Core.Repo` (`use Repo.Pg`, `@behaviour Core.Repo`) |
| `Core.Codec` | `Facade`, `Plugin`, `Redump` | рядом нужен сам `Core.Codec` (`use Core.Codec`) |
| `ProjectWeb.<Api>.<Version>.<Resource>` | `Params` | лист занят `Core.Web.Params` (`alias Core.Web.Params` в контроллере): разбор входа ресурса адресуется через родителя (`<Resource>.Params.Filter`) |

Совпадение со **std-модулем, которого в файле нет**, конфликтом не считается: `alias Core.Version`
затеняет `Version` из Elixir осознанно — semver в домене не используется. Появилась нужда в
затенённом модуле — звать его полным путём (`Elixir.Version.match?/2`), а не переименовывать свой.

Когда родитель имена не разводит (`Core.Repo` и `Repo` другого пространства — оба листа зовутся
`Repo`), остаётся полный путь для одного из двух; `as:` — последнее средство, и только на одном
из конфликтующих.

Листовые модули без вложенности (`Error`, `Exc`, `Context`) — алиасить напрямую, без `as:`.

Алиасы модулей приложения (профили Codec, репозиторий агрегата) —
`deps/core/docs/rules/app/20-agreements.md`, «Алиасы приложения». Кастомные Prim профиля,
entity-плагины и фасад — `11-domain.md`, «Codec (Prim и Entity)».

### Dump/load только через фасад

Вложенные сущности и соседние типы — **только** через фасад (`InCodec` / `OutCodec`) или через
аргумент `codec` внутри плагина; звать модуль чужого плагина напрямую — MUST NOT. Правила и
примеры — `11-domain.md`.

## Владение модулем

Модуль живёт в namespace подсистемы, чей контракт он реализует: `Core.DAO.*` — обвязка `Ecto.Repo`
потребителя, `Core.Web.*` — граница HTTP, `Core.Es.*` — event sourcing. `Core.Helper` — только
helper'ы без подсистемы: модуль там MUST NOT ссылаться на внешние библиотеки (`Ecto.*`, `Plug.*`,
`Phoenix.*`, клиенты брокеров, `Cachex`).

Прецеденты: аксессоры ключей контекста живут у владельца значения в `__ctx__.ex` (ADR-0126),
wire-формат — у адаптера (`10-architecture.md`, «Wire-формат принадлежит адаптеру»). Общее
правило и переезд — ADR-0112.

Проверяется: `make boundary-check` (правило `helper-purity`, только `lib/core/helper/**`; список
внешних библиотек задан в правиле — новая библиотека подсистемы добавляет туда корень).

## Правило понижения

Требуется придерживаться правила понижения.

**Правило понижения** — организация кода, при которой модуль читается как последовательный рассказ
сверху вниз. За каждой функцией следуют функции следующего уровня абстракции; читатель
последовательно спускается по уровням абстракции.

Основные характеристики:

- Код читается как хорошо написанная газетная статья
- Сначала — высокоуровневые концепции и алгоритмы
- Степень детализации увеличивается к концу файла
- В конце — функции и подробности низшего уровня
- Взаимозависимые функции — в нисходящем порядке (вызываемая ниже вызывающей)

Так проще понять структуру модуля по начальным функциям, не погружаясь сразу в детали реализации.

## Разделители внутри модуля

Маркера два, и это два уровня одной модели, а не два режима разметки:

- `# ---` — падение уровня абстракции внутри блока: ниже идут детали реализации того, что выше;
- `# ===== <имя> =====` — граница смыслового блока, то есть возврат уровня наверх.

Публичное — `def` / `defmacro` / `defguard` / `defdelegate`; приватное — `defp` / `defmacrop` /
`defguardp`. Переходом считается любая пара из этих списков.

Форма — ровно `# ---` и `# ===== <имя> =====` (пять `=` с каждой стороны), отступ — как у
определений модуля (внутри условной сборки `if Code.ensure_loaded?(…)` — как у определения под
маркером), пустая строка сверху и снизу. Маркер MUST стоять перед `@doc` / `@spec` первой
функции, а не между спекой и определением.

Внутри `quote` разделитель MUST NOT: он принадлежит модулю, куда инжектится код. Вложенный
`defmodule` размечается самостоятельно — со своим счётом блоков. Модуль без публичных функций
(например `<Aggregate>.Event.Codec`, где публичный API генерирует макрос) разделителя не требует:
отделять нечего. В `test/**` вне `test/support/**` разметка MAY — приватные хелперы идут после
`test`-блоков; форма маркеров общая.

Проверяется: `make layout-check` (`scripts/layout_lint.exs`) — форма маркеров, наличие на каждом
переходе, счёт блоков и хвостовой блок, `# ---` перед блоком `общее`, маркер внутри `quote`, блок
приватного по его прямым локальным вызывающим (один блок — в нём, несколько — `общее`); в
`test/**` вне `test/support/**` — только форма.

Почему уровня два и почему общий приватный живёт в хвосте — ADR-0012
(`docs/adr/0012-module-separators.md`).

### Переход к приватным (`# ---`)

Переход public → private MUST размечаться строкой `# ---`, и **на каждом** переходе: по правилу
понижения приватный хелпер стоит сразу под своим публичным вызывающим, и таких переходов в модуле
несколько. Каждый читается как «ниже детали реализации того, что выше».

```elixir
def archive(%Agg.ID{} = id, %Context{} = context), do: archive_many([id], context)

# ---

defp archive_groups(groups, by, context) do
```

### Блоки (`# ===== … =====`)

Возврат private → public — не продолжение прежнего рассказа, а начало нового: уровень абстракции
вернулся наверх. Такой возврат открывает блок и MUST быть предварён `# ===== <имя> =====`.

- модуль с одним блоком маркер `# ===== =====` MUST NOT нести — отделять нечего, хватает `# ---`;
- модуль с двумя и более блоками размечает каждый блок, включая первый;
- имена блоков — русские (`билдер`, `опции профиля`); английское имя MAY, только если это термин
  кода (`dump`, `load`, `coerce`, `decide`, `evolve`).

```elixir
# плохо — публичная функция после приватных: возврат наверх не виден
defp to_datetime_fmt(%DateTime{} = dt, :datetime), do: dt

@spec load_builtin(module(), term(), atom()) :: Result.t()

def load_builtin(mod, raw, _kind) when is_atom(mod), do: mod.new(raw)

# хорошо — возврат наверх и есть граница блока
defp to_datetime_fmt(%DateTime{} = dt, :datetime), do: dt

# ===== load =====

@spec load_builtin(module(), term(), atom()) :: Result.t()

def load_builtin(mod, raw, _kind) when is_atom(mod), do: mod.new(raw)
```

### Общие приватные

Приватный, вызываемый более чем из одного блока, MUST жить в хвостовом блоке `# ===== общее =====`:
деталью одного блока он не является и под любым из вызывающих читается как чужой. Блок `общее` —
только последний в модуле; `# ---` перед ним и внутри него MUST NOT: переход к его приватным
размечает сам маркер блока, а внутри отделять нечего.

Хвост из **всех** приватных модуля — MUST NOT: правило понижения держит хелпер под его публичным
вызывающим, и в `общее` уезжает только тот, у кого вызывающий не один.

## `do:`-форма

Область — `if`, `unless`, `with`. В `do:`-форме тело MUST занимать одну физическую строку, а каждый
блок (`do:`, `else:`) MUST стоять со своей строки под шапкой. «Помещается» — вся строка `do: <тело>`
вместе с отступом укладывается в `line_length` после `mix format` (в библиотеке — 120).

- Тело не помещается или занимает больше одной строки — блочная форма `do … end`; перенос тела под
  `do:` (`do:` и тело на разных строках) MUST NOT.
- Несколько блоков (`do`/`else`) — все в `do:`-форме или все блочные; смешение MUST NOT, включая
  `else:` с многострочным значением в скобках при `do:` в одну строку.
- `with` с многострочной шапкой: `do:` со своей строки, выровнен по клаузам `<-`.
- `def …, do: …` — вне нормы; `if`/`unless`/`with` в теле такой функции норме подчиняется.

```elixir
# плохо — `do:` на строке шапки, тело сливается с условием
if ready?, do: process(job)

# хорошо — шапка отдельно, блок со своей строки
if ready?,
  do: process(job)

# плохо — тело перенесено под `do:`
if ready?,
  do:
    process(job)

# хорошо — тело не помещается в строку: блок `do … end`
if ready? do
  process(job)
end
```

```elixir
# плохо — `else:` многострочный, `do:` в одну строку
with {:ok, user} <- fetch(id),
  do: user,
  else: (error ->
    log(error)
    error
  )

# хорошо — все блоки в `do:`-форме
with {:ok, user} <- fetch(id),
     do: user,
     else: (error -> error)

# хорошо — все блоки блочные
with {:ok, user} <- fetch(id) do
  user
else
  error ->
    log(error)
    error
end
```

Проверяется: `mix credo --strict` (`CredoChecks.ShortDo`, `scripts/credo_checks.exs`).

## Стиль кодирования

Опции `use` MUST стоять каждая на отдельной строке, в том числе единственная, и ни одна
MUST NOT оставаться в строке `use`. `use` без опций — норма. Список атомов MUST описываться
через `~w(...)a`.

```elixir
# хорошо
use ExUnit.Case,
  async: true
```

Проверяется для опций `use`: `mix credo --strict` (`CredoChecks.UseOptsPerLine`,
`scripts/credo_checks.exs`).

### Составной возврат

Область — литерал возврата и вложенные в него литералы.

Слот с именем — значение пары карты, поле структуры, значение пары keyword-списка с
литеральным ключом — MAY оставаться вызовом: имя стоит рядом со значением. Результат вызова —
элемент кортежа или списка без имени вместе с другими значениями — MUST быть привязан к
переменной до сборки литерала: роль элемента читается только по позиции. Результат вызова —
ключ пары карты — MUST быть привязан к переменной до сборки литерала: ключ имени не задаёт.
Результат вызова — элемент кортежа или списка внутри значения слота с именем — MUST быть
привязан на тех же основаниях. Вызов MAY остаться всем возвращаемым значением без привязки.
Привязка MAY быть `=`-клозой `with`; когда тело помещается в строку `do: <тело>`, используется
короткая `do:`-форма («`do:`-форма»), иначе — блочная.

```elixir
# плохо — результат ожидания — вложенный вызов внутри возвращаемого кортежа
with {:ok, version} <- Order.Process.execute(id, :current, command, context),
     do: {:ok, {Order.Projection.awaited(Order, id, Keyword.fetch!(opts, :wait)), id, version}}

# хорошо — ожидание привязано в цепочке; кортеж читается как три значения
with {:ok, version} <- Order.Process.execute(id, :current, command, context),
     awaited = Order.Projection.awaited(Order, id, Keyword.fetch!(opts, :wait)),
     do: {:ok, {awaited, id, version}}

# хорошо — имя значения задаёт ключ пары: привязка не нужна
%{id: id, label: String.upcase(label)}
```

### Вложенный `with`

`with` в теле `do` другого `with` — MUST NOT: шаги одного разбора читаются одной цепочкой.
Промежуточный шаг MAY быть `=`-клозой того же `with`: привязка выполняется после совпадения
предыдущих клауз, как и тело. Не удаётся свести к одной цепочке — сигнал к рефакторингу:
вложенный разбор SHOULD выноситься в отдельную функцию.

```elixir
# плохо — вложенный with в теле
with :ok <- check_access(:create, context),
     {:ok, by} <- User.Current.get(context) do
  command = Cmd.Create.new(by)

  with {:ok, version} <- write(command, context),
       do: created(command, version, context)
end

# хорошо — привязка и результат в одной цепочке
with :ok <- check_access(:create, context),
     {:ok, by} <- User.Current.get(context),
     command = Cmd.Create.new(by),
     {:ok, version} <- write(command, context),
     do: created(command, version, context)
```

### Карты-константы

Область — литеральная карта, которая является непосредственным значением атрибута модуля. С более
чем одной парой каждая пара MUST стоять на отдельной строке: карта читается как таблица. Одна пара
MAY оставаться в строке атрибута; `mix format` карту не разбивает.

- `@type` / `@typep` / `@opaque` / `@spec` / `@callback` — вне нормы.
- Структуры `%Mod{...}`, pattern-карты, карты внутри списков, keyword-списков и `for` — вне нормы.
- Вложенные карты значения не обходятся: проверяется только непосредственное значение атрибута.

```elixir
# плохо — реестр тегов одной строкой
@tag_by_mod %{Event.Placed => "order.placed", Event.ItemChanged => "order.item_changed"}

# хорошо — каждая пара на своей строке
@tag_by_mod %{
  Event.Placed => "order.placed",
  Event.ItemChanged => "order.item_changed"
}
```

Проверяется: `mix credo --strict` (`CredoChecks.ConstantMapPerLine`, `scripts/credo_checks.exs`).

### Опции `use`

Builder — модуль с `defmacro __using__`. Его опции объявляются атрибутами `@required_keys`,
`@optional_keys` и `@expression_keys`; режим разбора опции задаёт объявление, а не форма вызова
(ADR-0085).

- Пролог `__using__` MUST — `Core.Helper.Opts.expand!/3` → `validate!` → `literal!/3`: ключи и
  опции-литералы проверяются при раскрытии. Список опций MUST быть литеральным keyword-AST.
- Опция-литерал — значение, для которого после `expand!/3` (алиасы, `__MODULE__`, сигилы
  `~w()a` / `~D[]` / `~U[]`, унарный минус) истинно `Macro.quoted_literal?/1`.
- Опция-выражение (атрибут, вызов функции, захват `&Mod.fun/n`, `~r//`) MUST уходить AST-ом в
  атрибут тела через валидатор `<key>!`: публичный `@doc false` builder'а или value-вариант
  `Core.Helper.Opts`. Выражением опция объявляется, только если нелитерал разрешает контракт
  или он есть у реального вызова; `@moduledoc` builder'а MUST называть опции-выражения.
- Выражением MAY быть ключ записи внутри литеральной опции:
  `@expression_keys [fields: ~w(default)a]` оставляет AST ключу `default:` каждой записи
  `fields: [x: [...]]`, остальная опция — литерал (`Core.Struct`).
- Опция-модуль (`repo:`, `codec:`, `errors:` …) MUST быть литералом.
- Проверка по другому модулю SHOULD идти при раскрытии (`Core.Helper.Opts.module!`). У опции,
  чей модуль MAY быть вложен в вызывающего, — в теле через `<key>!` на
  `unquote(Macro.escape(value))`; `@moduledoc` называет такие опции. Проверка MUST падать на
  несобранном модуле (`Code.ensure_compiled/1` + `reject!`); `exports?` — только после неё.
- Код, генерируемый по проверке в теле, MUST стоять в месте `use` вторым
  `quote unquote: false`, а не в `@before_compile`.
- Builder, собранный из другого, MUST подключать его вложенным `use`. Ключ проверяет тот, кто
  его отбрасывает: отданный внутреннему как есть — внутренний, поглощённый или пересобранный —
  внешний. Читатель чужого ключа проверяет форму, без которой ключ не прочесть, и свои усиления.
- Функции ключей (`required_keys/0`, `optional_keys/0`, `expression_keys/0`) builder MUST NOT
  экспортировать; исключение — протокол `Core.Prim.Wrapper`.
- `quote bind_quoted:` в модуле с `__using__` — MUST NOT.

Ошибка опции (при раскрытии и в `<key>!`) — `CompileError` через
`Core.Helper.Opts.reject!(where, message)`; другие классы исключений MUST NOT.

- Префикс — `<метка builder'а>: <ключ>[: <элемент>…]: <текст>`, без модуля вызывающего; при
  композиции — метка внутреннего builder'а.
- `file:` / `line:` не передаются: строку `use` даёт стек.
- Несовпадение формы или типа — `ожидается <что>, получено <значение>` (`inspect/1`, AST —
  `Macro.to_string/1`); смысловое нарушение — свободный текст.

Проверки хуков `@before_compile` / `@after_compile` — о модуле, а не об опции: правило их не
задевает.

```elixir
# плохо — опции разбираются при вычислении тела, ключи — через проходные функции
defmacro __using__(opts) do
  quote bind_quoted: [opts: opts] do
    Helper.Opts.validate!(opts, Core.Enum.required_keys(), Core.Enum.optional_keys(), "Enum")
    @enum_name Keyword.fetch!(opts, :name)
  end
end

# хорошо — ключи и литералы при раскрытии, выражение — AST-ом в `<key>!`
@required_keys ~w(name)a
@optional_keys ~w(values codes)a
@expression_keys ~w(name)a

defmacro __using__(opts) do
  opts = Helper.Opts.expand!(opts, __CALLER__, "Enum")
  Helper.Opts.validate!(opts, @required_keys, @optional_keys, "Enum")
  opts = Helper.Opts.literal!(opts, @expression_keys, "Enum")

  quote do
    @enum_name Core.Helper.Opts.binary_value!(unquote(opts[:name]), :name, "Enum")
    @enum_values unquote(Core.Enum.values!(opts[:values], opts[:codes]))
  end
end
```

```elixir
# плохо — выражением объявлена вся `fields:`: атрибут вместо вида поля проходит раскрытие
@expression_keys ~w(fields)a

# хорошо — выражение только в `default:` записи, остальная `fields:` — литерал
@expression_keys [fields: ~w(default)a]

use Core.Struct,
  fields: [count: [type: :integer, default: @zero]]
```

Проверяется: `mix credo --strict` (`CredoChecks.UseOpts`, только `lib/`) — `quote bind_quoted:`
в модуле с `__using__`, первое употребление `opts` в `__using__` мимо `Helper.Opts.expand!/3` /
`Prim.Opts.prepare!`, функции ключей вне `Core.Prim.Wrapper`.

### Схема опций функции

Функция, которая сама читает свои опции (`CONTEXT.md`, «Опции функции»), объявляет схему опций
`@opts_schema` над `def` в модуле с `use Core.Options`: в `lib/` библиотеки — MUST, у потребителя —
MUST для нового и изменяемого кода (существующий код — ратчет `ignore:`, структурное исключение —
строка `DEBT.md`; `deps/core/docs/rules/app/20-agreements.md`, «Схема опций и ратчет»). В `lib/`
библиотеки `Keyword.validate!` и ручная клауза проверки типа опции у такой функции — MUST NOT.

- Схема — NimbleOptions, у каждого ключа `doc:` строкой. Тело получает опции с умолчаниями и
  читает их `Keyword.fetch!/2` без запасного значения; ключ без `default:` — `Keyword.get/2`, тоже
  без запасного значения: его отсутствие — штатный случай, а умолчание, зависящее от другой опции
  или аргумента, тело вычисляет само (`Keyword.get(opts, :name) || derived`).
- Custom-тип схемы (`{:custom, mod, fun, args}`) MUST быть чистой функцией значения и `args`: без
  env, ETS, процессов и часов. У схемы без обязательных ключей вызов с `[]` NimbleOptions не
  проходит, а получает умолчания, проверенные при сборке: зависящий от рантайма валидатор ответил бы
  на `[]` по состоянию сборки, а на непустых опциях — по текущему.
- Ключ-Prim — `{:struct, Mod}` либо custom-тип `Core.Options.Type` (`prim/2`; обязательный ключ —
  `prim_option/2`). Сырое значение в Prim custom-тип MUST NOT переводить (`Mod.new/1`): отказ
  схемы — `ArgumentError`, ошибка программиста, а невалидный ввод — `{:error, %Error{}}` («Safe vs
  bang»). Переводит вызывающий либо тело функции через `with`, схема тогда проверяет базовый тип.
- Схема MUST стоять у публичной точки входа — функции, через которую опции приходят от вызывающего
  или по его конфигурации от фреймворка: строка дерева → `start_link/1`, `plug Mod, opts` →
  `init/1`. У места использования она стоит, только когда точка входа нести её не может: функция
  генерируется в `quote`, объявлена `defdelegate` или отдаёт `opts` целиком функции со своим
  контрактом (Ecto, `Core.DAO.Transact.run/3`, функция со схемой) — такая точка входа схему
  MUST NOT: ключи проверяет тот, кому они переданы. На одном пути схема одна: скрытый получатель
  (`init/1` за `start_link/1`) её не несёт.
- Опции в голове функции со схемой MUST быть переменной; guard на них — только `is_list/1`.
- Конструктор из keyword (`new(opts)`) читает свои опции сам: схема над ним — как у любой функции
  (`Core.Mq.Stream.Credentials.new/1`). Поля значения — опции конструктора, а не «данные в форме
  опций».
- Параметр `opts` у `def` в `lib/` — только опции самой функции. Keyword, который функция сама не
  читает, — опции объявления Prim, опции `use`, отданные функции builder'а, уже проверенные опции
  вызывающего, — MUST называться иначе (`pipeline_opts`, `type_opts`, `use_opts`): проверку ниже
  включает имя `opts`.
- `@spec` пишет автор, тип опций — `keyword()`.
- Данные в форме опций, которые не последний аргумент функции (элементы позиционного списка),
  проверяются `Core.Options.validate!/3` по схеме, собранной `NimbleOptions.new!/1` в атрибуте
  модуля. Опции самой функции так MUST NOT: их проверяет `@opts_schema`.
- Проверка после схемы (межключевая, по соседнему модулю) MUST отказывать `ArgumentError` с тем же
  префиксом `<Mod.fun/n>:`, что и схема: из одной функции — один формат отказа.
- Схема MUST стоять над `@doc` функции, а описание опций MUST вставляться в `@doc` интерполяцией
  `#{Core.Options.docs(@opts_schema)}` под заголовком `## Опции`. Состав опций прозой — MUST NOT:
  проза разойдётся с проверкой. Пустой hover ElixirLS в файле самой функции — ожидаемая цена
  (ADR-0086, «Решение»).
- В `@moduledoc` описание опций — MUST NOT. Опции OTP-процесса описывает `@doc` его
  `start_link/1`; атрибут схемы, который читает ещё `child_spec/1`, объявляется после шапки модуля.
- `@opts_schema` над `defp` / `defmacro` и внутри `quote` генерируемого кода — MUST NOT. Опции
  `use` разбирает `Core.Helper.Opts` («Опции `use`»).

```elixir
# плохо — опечатка в ключе проверяет только Keyword.validate!, тип значения — никто
def run_once(projection, opts \\ []) when is_atom(projection) and is_list(opts) do
  [batch_size: batch_size] = Keyword.validate!(opts, batch_size: 100)
  ...
end

# хорошо
use Core.Options

@opts_schema [batch_size: [type: :pos_integer, default: 100, doc: "Сколько событий читает пачка."]]
@doc """
Прогнать одну пачку проекции.

## Опции

#{Core.Options.docs(@opts_schema)}
"""
@spec run_once(module(), keyword()) :: outcome()

def run_once(projection, opts \\ []) when is_atom(projection) and is_list(opts) do
  batch_size = Keyword.fetch!(opts, :batch_size)
  ...
end

# плохо — невалидный внешний ввод становится ArgumentError, а не {:error, %Error{}}
@opts_schema [owner_id: [type: {:custom, __MODULE__, :owner_id, []}, doc: "Владелец."]]
def owner_id(raw), do: Result.map_error(Owner.ID.new(raw), &to_string/1)

# хорошо — схема проверяет Prim, сырое значение переводит вызывающий
@opts_schema [owner_id: [type: {:struct, Owner.ID}, doc: "Владелец."]]
```

Отказ вызова — `ArgumentError` `"<Mod.fun/n>: <сообщение NimbleOptions>"` до входа в тело. Почему
подмена `def`, а не обёртка, — ADR-0086 (`docs/adr/0086-function-opts-schema.md`).

Проверяется: `CompileError` сборки. `Core.DefAnnotation` — размещение атрибута: над `defp` /
`defmacro` / `defmacrop` / `defdelegate`, перед второй клаузой, между головой без тела и первой
клаузой, висячий атрибут. `Core.Options` — ключ без `doc:`, значение вне схемы, паттерн или guard
кроме `is_list/1` на опциях, видимый `@doc` без вставки `docs/1` её схемы, функция со схемой без
`@doc` и `@impl` в модуле, у которого `@moduledoc` не `false`; функция
`lib/`, читающая опции мимо схемы, — `mix credo --strict` (`CredoChecks.OptsSchema`,
`scripts/credo_checks.exs`): `Keyword.validate!(opts, …)`, `Keyword.get/fetch/fetch!(opts, …)` и
`opts[:…]` в публичной функции без `@opts_schema`, в том числе через приватную функцию модуля.
Проверка видит только параметр с буквальным именем `opts`: опции под другим именем она пропускает.
Не срабатывает на обратном вызове с `@impl`, на функции, отдающей `opts` целиком дальше (аргументом
вызова, в спецификации ребёнка), и в модулях разбора опций как данных (параметр `parsers:`
проверки).

### Владелец ключей опций

У каждого keyword-параметра один владелец ключей; механизм проверки следует из владельца.

| Вид | Владелец | Механизм | Отказ |
|---|---|---|---|
| Свои ключи функции | функция | `use Core.Options`, `@opts_schema` над точкой входа; чтение `Keyword.fetch!/2` / `Keyword.get/2` без запасного значения; `@doc` через `Core.Options.docs/1` | `ArgumentError` до тела |
| Опции `use` / builder | макрос | `Core.Helper.Opts.expand!/3` → `validate!` → `literal!/3`; атрибуты `@required_keys`, `@optional_keys`, `@expression_keys` (соглашение builder'а); литеральный keyword-AST | `CompileError` через `reject!` |
| Опции процесса | `start_link/1` (у плага — `init/1`) | схема над `start_link/1`; типы и фрагменты — `Core.Helper.StartOpts` (`name_option/0,1`, `shutdown_option/2`, `process!/3`, `child_spec/3`) | `ArgumentError` в `start_link/1` |
| Данные в форме опций (конфигурация, элементы позиционных списков) | граница модуля | `Core.Options.validate!/3` по `NimbleOptions.new!/1` в атрибуте модуля; внешний ввод — `Params`/`Prim`, не `Options` | `ArgumentError` на границе |
| Чужие ключи, отданные дальше (Ecto, `Core.DAO.Transact.run/3`, `child_spec`) | получатель | схему MUST NOT; параметр называть не `opts` | проверяет получатель |

Внешний ввод в `Options` MUST NOT приходить: он разбирается на границе в доменные значения
(`11-domain.md`, «Сырое и доменное значение»).

Схема одна на путь: точка входа несёт её, скрытый получатель (`init/1` за `start_link/1`) — нет;
`child_spec/1` — пасс-тру (ADR-0086). `Core.Helper.StartOpts` — не язык проверки, а типы и
фрагменты схемы. Ратчет у потребителя и запрет обхода комментарием —
`deps/core/docs/rules/app/20-agreements.md`, «Схема опций и ратчет».

### Аннотация над определением

Механику «атрибут над определением оборачивает тело» владелец аннотации получает от
`Core.DefAnnotation` (ADR-0102, ADR-0103): `install/3` в своём `__using__`, `declare/1` и
`wrap/3` как колбэки.

- Виды определений владельца объявляет `kinds:` у `install/3`: литеральный непустой список без
  повторов из `:def` и `:defp`, по умолчанию `[:def]`. Иное — `CompileError` при `use`.
- Атрибут владельца MUST стоять только над видом из `kinds:` и перед первой клаузой. Над
  `defmacro` / `defmacrop` / `defdelegate` / `defguard` / `defguardp`, над видом вне `kinds:`,
  перед второй клаузой и без определения за ним сборка падает с `CompileError` движка. Голова
  без тела MAY нести атрибут: он объявляется на полной арности.
- Подмена общая: в модуле с любым владельцем движок стоит и над `def`, и над `defp`. Вид вне
  набора владельца — прозрачный pass-through; аннотация над ним MUST NOT игнорироваться молча.
- Виды в текстах отказов MUST перечисляться в каноническом порядке `def, defp`; порядок в
  `kinds:` на текст MUST NOT влиять.
- `declare/1` MUST вызываться один раз на функцию и возвращать state; `wrap/3` MUST получать
  этот state на каждой клаузе, а `ctx.value` — значение атрибута. Работу, не зависящую от
  клаузы, `declare` MUST NOT повторять в `wrap`.
- Вида определения в `Context` нет, и `kinds:` MUST NOT попадать в `Context.options`.
- `@doc` над `defp` Elixir отбрасывает с warning: владелец с `:defp` MUST NOT требовать `@doc`.
- Несколько владельцев над одной функцией MUST вкладываться в порядке `use`: первый `use` —
  внешний слой. Другого источника порядка слоёв нет.
- Колбэк MUST возвращать `Core.Result`: `declare/1` — `{:ok, term()}`, `wrap/3` — `{:ok, ast}`;
  `{:error, reason}` — строка или исключение. `%Error{}` в колбэке compile-time MUST NOT.
- Ошибку владельца движок поднимает `CompileError`
  `<label>: <fun>/<arity>: <reason>`; текст размещения атрибута — движка, владелец его MUST NOT
  писать.
- Голову функции владелец разбирает `Core.DefAnnotation.Head` (`args/1`, `guards/1`,
  `last_arg/1`, `vars/1`); свой обход головы в владельце MUST NOT.

Проверяется: `CompileError` сборки (`Core.DefAnnotation`) — размещение атрибута, чужой вид,
`kinds:`, висячий атрибут, повторный `use` владельца и занятое имя атрибута, отказ
`declare/1` / `wrap/3`.

### Однострочные клаузы

Однострочные клаузы одной функции (одно имя и арность, `def name(…), do: …` в одной физической
строке) MUST идти подряд, строка за строкой, без пустых строк и маркеров `# ---` между ними:
такая группа читается как одна таблица «вход → выход», и разрыв выдаёт её за разные функции.

```elixir
# плохо — пустая строка рвёт таблицу клауз
def dump(nil), do: nil

def dump(value) when value in @enum_values, do: Atom.to_string(value)

# хорошо
def dump(nil), do: nil
def dump(value) when value in @enum_values, do: Atom.to_string(value)
```

### Вложенные колбэки: `bind`

Bracket-функция принимает колбэк последним аргументом (`File.open/3`,
`Core.DAO.Transact.run/3`, `:timer.tc/1`), и цепочка таких вызовов растёт вправо.
Разворачивать её MAY `Core.Bind.bind/1` (`import Core.Bind`): строка `pattern <- call`
становится колбэком для всего, что ниже.

- Шаг, которому подходит имя, SHOULD выносить в приватную функцию, а не в строку `bind`:
  имя объясняет шаг, `bind` — нет.
- Транзакция всего тела функции — `@transact` (`Core.Transact`, `13-repos.md`): охват и
  повтор те же, тело MAY остаться `with`. `bind do [] <- Transact.run(DAO, _) … end` как
  обёртка всего тела — MUST NOT: каждый шаг с результатом тогда несёт `Result.and_then`.
- Транзакция части тела — эту часть SHOULD выносить в `defp` с `@transact`. Вложенный
  `Transact.run` внутри `bind` MAY остаться, когда шагу нужны локальные всего тела: вынос
  превратил бы их в список аргументов.
- Шаг с результатом — `pattern <- Result.and_then(call)` (`Core.Result.and_then/2`, `result.try`
  из Gleam): `x <-` принимает `{:ok, x}`, `[] <-` — `:ok`, ошибка становится итогом блока,
  не-результат справа — `FunctionClauseError`.
- Смешанная цепочка (bracket-шаги и шаги с результатом) MAY через `bind`; чистая цепочка
  результатов — `with` или `bind`, выбор автора.
- Ошибку, которой нужна обработка по клаузам, SHOULD разбирать `with` с `else`. У `bind` `else`
  нет: ошибка шага правится `Result.map_error/2` справа до `Result.and_then/2`, ошибка блока —
  `bind do … end |> Result.map_error(…)` или `|> case do … end` с клаузой пропуска успеха.
  Почему `else` у `bind` не будет — ADR-0026 (`docs/adr/0026-bind-result-steps.md`).
- Форма слева задаёт параметры колбэка: `x` / `{:ok, x}` — один, `[]` — нуль-арный,
  `[a, b]` — двухарный; промах паттерна — `FunctionClauseError`. Список-паттерн MUST оборачивать
  в список параметров: `[[a, b]] <-` даёт `fn [a, b] ->`.
- Хвост после колбэка задаётся маркером `_` среди аргументов верхнего уровня
  (`Transact.run(DAO, _, timeout: :infinity)`).
- Справа от `<-` MUST стоять вызов, принимающий колбэк последним аргументом; литерал,
  оператор, сигил и форма с `do`-блоком дают `CompileError`.

```elixir
# плохо — два уровня отступа ради двух bracket-вызовов
File.open(path, [:read], fn io ->
  :timer.tc(fn ->
    IO.read(io, :line)
  end)
end)

# хорошо
bind do
  io <- File.open(path, [:read])
  [] <- :timer.tc()
  IO.read(io, :line)
end

# плохо — bind ради обёртки в транзакцию: каждый шаг уходит в Result.and_then
bind do
  [] <- Transact.run(DAO, _)
  settings <- Result.and_then(@repo.get_by_owner_id(owner_id, version, context))
  settings <- Result.and_then(apply_attrs(settings, owner_id, attrs))
  _saved <- Result.and_then(@repo.save(settings, context))
  :ok
end

# хорошо — транзакция аннотацией (`use Core.Transact`), тело остаётся with
@transact []
def update_settings(owner_id, version, attrs, %Context{} = context) do
  with {:ok, settings} <- @repo.get_by_owner_id(owner_id, version, context),
       {:ok, settings} <- apply_attrs(settings, owner_id, attrs),
       {:ok, _saved} <- @repo.save(settings, context),
       do: :ok
end
```

Проверяется: `test/core/bind_test.exs` — шаг с результатом, не-результат справа,
`CompileError` на `else` и на не-вызов справа от `<-`.

### Safe vs bang

В application-flow с контрактом `:ok | {:error, _}` / `{:ok, T} | {:error, _}` предпочитать safe API
(`get`, `new`, `from_events`, …), а не bang.

Bang (`get!`, `new!`, `raise Exc`, …) — только на явных bang-границах. Исключения: Schema
bang-mappers (`to_entity!` / `to_model!`) на call site своих строк / persist валидного domain;
реконструкция события `InCodec.load!` в тестах (`Core.Es.Store.Test.events!`); аксессор текущего
пользователя (`use Core.Context.Accessor`) `get!/1` в ACL-фильтре; compile-time константы
(Prim-константа в атрибуте модуля (`new!`) и т.п.); OTP/config init; загрузка потока
`Core.Es.Store.load_fold_rows/4` при свёртке в `Core.Es.Aggregate.Repo.Pg` (нечитаемое событие
— исключение, сбой хранилища ключей — `{:error, _}`, `13-repos.md`); `codec.load!` id владельца
в `find/2` модуля ключа (`use Core.Es.KeyReservation`) — строку резерва пишет `append`
репозитория, и нечитаемый id — исключение; любая чистая операция над событием и константами кода
(Prim, реестр, заданный литералом в коде) в `evolve/2` event-sourced агрегата — колбэк
возвращает голое состояние (`@callback evolve(state, event) :: struct()`), вернуть `{:error, _}`
ему некуда, а отказ такой операции — нечитаемое событие или ошибка программиста, и он исключение,
как загрузка потока при свёртке.

Schema-мапперы (dual API `to_entity` / `to_entity!`) — какой вызов на каком call site:
`13-repos.md`, раздел «Schema»; события страницы потока грузятся safe — там же, «Страница потока».

Конверсия datetime-Prim в domain flow (мутации агрегатов), кроме `evolve/2`:
только `from` + `with` (`CreatedAt.from`, `UpdatedAt.from`, `Es.Event.At.from`, …), не `from!` и
без обёрток вроде `event_at/1` — на call site сразу `Es.Event.At.from(at)`.

Текущее время в Result-flow: `now` + `with` (`CreatedAt.now()`, …); bang-границы / OTP / тесты —
`now!`. Это доменное время; инфраструктура библиотеки берёт реальное через `new` (`11-domain.md`,
«Доменное время (`Core.Clock`)»).

Repo Specs / ACL-фильтры, которым по контракту **обязан** быть current user в `Context` (например
`get!/1` аксессора текущего пользователя (`use Core.Context.Accessor`) в ACL-фильтре): отсутствие
ID — ошибка программиста; bang допустим.

### Использование try

Если тело try больше одной строки — вынести в отдельную приватную функцию.

При работе с ресурсами использовать конструкцию try after для гарантированного
закрытия/очистки, при условии, что нет более специализированного решения.

## Связанные правила

- Архитектура и границы библиотеки — `10-architecture.md`
- Домен, `Prim`, `Codec` — `11-domain.md`
- Ошибки — `12-errors.md`
- Репозитории и Schema-мапперы — `13-repos.md`
- События и outbox — `14-events-outbox.md`
- OTP — `17-otp-concurrency.md`
- Тесты — `19-testing.md`
- Метрики, трейсы, логи — `21-observability.md`
