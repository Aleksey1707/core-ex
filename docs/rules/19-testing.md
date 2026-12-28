# Тесты

- **Область.** `test/**` библиотеки; у потребителя — его case-модули, фикстуры и тесты.
- **Читать перед.** Новым тестом или case-модулем; тестом кодека, репозитория, агрегата,
  процесса, Enum, события или цепочки доставки outbox; правкой тестовой обвязки в `test/support`.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Case-модули

| Case | Когда |
|---|---|
| `ExUnit.Case` | чистые модули: Prim, Enum, Codec, хелперы |
| `ProjectTest.DataCase` (в самой библиотеке — `Core.DataCase`) | всё, что ходит в Postgres (Ecto Sandbox) |
| `Core.Es.EventCompatCase` | golden-фикстуры событий, один тест-модуль на агрегат (см. «Совместимость событий») |
| `Core.Es.ProjectionCase` | очистка `clear/0` проекции на golden-фикстурах, один тест-модуль на проекцию (см. «Проекции») |
| `Core.Repo.ConstraintErrorsCase` | сверка `constraint_errors` с `changeset/2` и БД, один тест-модуль на приложение (см. «`constraint_errors`») |
| `Core.Enum.DocsCase` | описание каждого значения `Core.Enum` в `@moduledoc`, один тест-модуль на приложение (см. «Enum: описания и внешние коды») |
| `Core.Labels.CompletenessCase` | полнота подписей событий, один тест-модуль на приложение (`11-domain.md`, «Ратчет полноты») |
| `Core.Web.ApiSpecCase` | спецификации OpenAPI: страница выборки — в query, один тест-модуль на приложение (`deps/core/docs/rules/app/15-web-api.md`, «Поверхности и версии») |

Тестовая обвязка библиотеки живёт в `test/support`: `Core.DataCase`, `Core.TestRepo` (роль
`Project.Infra.DAO`), `Core.CodecFixture.*` (роль `Project.Codec.*`); фикстуры `Core.*Fixture`,
дублёр
`Core.MqFake` и контрактные наборы `Core.*Contract` — по каталогу. Процессы, которые в
приложении поднимает его supervisor, стартуют в `test/test_helper.exs`.

`async: true` по умолчанию. `async: false` — только по одной из трёх причин, и уборка у каждой
своя:

| Причина | Примеры | Уборка |
|---|---|---|
| глобальное состояние | app env, именованный процесс, консолидация протоколов, экспортёр OTel (`Core.OtelFixture.attach/0`) | MUST восстанавливать в `on_exit` |
| общий sandbox | прогон или `await` проекции («Проекции»), процесс, стартующий внутри вызова («Процессы») | `on_exit` не нужен: DataCase при `async: false` ставит shared mode, запись откатывает sandbox |
| гонка двух транзакций | участники коммитят мимо sandbox («Гонки транзакций») | MUST убирать запись в `on_exit` |

Проверяется: `Credo.Check.Refactor.PassAsyncInTestCases` — `async:` задаётся явно.

Фикстуры MUST собирать агрегат доменными конструкторами (`Event.Mod.new`,
`test/support/prim_fixture.ex`), начальное состояние — `struct(Agg, id: id)`, а не Ecto fixtures
и не строками в БД мимо репозитория: иначе тест проверяет схему, а не домен.
Фикстура event-sourced агрегата собирает состояние командами и пишет события `append`, а не
строки в таблицу проекции: иначе тест проверяет проекцию, а не агрегат.

Репозитории тестируются через behaviour: `@repo Config.repo!(Behaviour)` атрибутом в теле
тест-модуля (`13-repos.md`, «DI»). Это `compile_env` под макросом — внутри `setup` и `test` он
даёт ошибку. Подмена реализации на тестовую — ключом в `config/test.exs`, а не другим call site.
При `shadow_copy?: true` контекст готовится как `Context.new() |> Repo.Sc.init()`.

### Гонки транзакций

Тест гонки двух транзакций (конкурентная запись одной версии, резерв одного ключа) MUST идти
мимо sandbox: под ним все процессы теста делят одно соединение и одну транзакцию, а блокировка,
которую ждёт второй участник, межтранзакционная.

- Каждый участник MUST держать свою транзакцию в `Ecto.Adapters.SQL.Sandbox.unboxed_run/2`.
- Тест MUST быть `async: false`: запись участников коммитится по-настоящему и видна соседям.
- Записанное участниками тест MUST убирать сам в `on_exit`: отката sandbox у этой записи нет.
- Когда коммитить по-настоящему должны и процессы, которых тест не порождает (дерево проекций),
  MAY `Ecto.Adapters.SQL.Sandbox.mode(repo, :auto)` на модуль с возвратом `:manual` в `on_exit`.

```elixir
# плохо — участники в sandbox теста: соединение и транзакция у них одни, второму нечего ждать
use ProjectTest.DataCase,
  async: true

defp participant(test), do: Task.async(fn -> Transact.run(DAO, fn -> serve(test) end) end)

# хорошо — участник на своём соединении мимо sandbox, запись убирается в on_exit
use ExUnit.Case,
  async: false

setup do
  on_exit(fn -> Sandbox.unboxed_run(DAO, fn -> DAO.query!("TRUNCATE es_events") end) end)
end

defp participant(test) do
  Task.async(fn -> Sandbox.unboxed_run(DAO, fn -> Transact.run(DAO, fn -> serve(test) end) end) end)
end
```

## Codec: round-trip

`<Aggregate>.Schema.to_entity/to_model` пишутся руками, поэтому каждый Codec-плагин MUST иметь
round-trip-проверку `entity |> dump() |> load() == entity`.

- Примерный тест (один-два инстанса) — минимум.
- Property-based (`stream_data`) — для типов с комбинаторикой полей (списки вариантов,
  вложенные структуры, nullable-поля): генератор доменных значений + `check all`.

Round-trip на текущем коде **не** ловит переименования: меняются обе стороны сразу.
От этого защищают golden-фикстуры (см. ниже).

Плагин по полям (`fields:`) и нагрузка `Core.Es.Event.Payload` — не исключение: round-trip MUST и
для них — он проверяет объявление автора, а не генератор. Событие с нагрузкой по полям покрывается
golden-фикстурой, как событие ручного кодека (`14-events-outbox.md`, «Golden-фикстуры»): wire-ключ
по умолчанию — имя поля (`docs/adr/0056-codec-plugin-by-fields.md`, «Цена»).

### View: round-trip неприменим

`<Aggregate>.View.Codec` — dump-only (`loadable: false`), обратного преобразования у него нет.
Вместо round-trip MUST:

1. тест `to_view/1` своего `ReadRepo` (в узкой схеме или `.Pg`) на полной строке — все колонки,
   включая nullable (тотальная функция: `nil` обязан пройти, а не упасть);
2. проверка формата `OutCodec.dump(view)` — id, даты и decimal совпадают с дампом
   соответствующего Prim (`OutCodec.dump(Agg.ID.new!(raw))` и т.п.), иначе wire read-пути
   молча разъедется с агрегатным;
3. `OutCodec.load(<Aggregate>.View, _)` поднимает `ArgumentError` — плагин остаётся dump-only.

### jsonb на read-пути: контракт wire

Полиморфная нагрузка (снимки, состояния шагов) переводится в формат внешнего профиля по
спеке `Core.Codec.Redump` (`13-repos.md`). Спека с ручной частью — колбэк `redump_spec/1` или
`jsonb: {Модуль, :функция}` — декларация, и она обязана иметь исполняемую проверку:
`entity |> InCodec.dump() |> json_roundtrip() |> Redump.run(spec, OutCodec)` MUST равняться
`entity |> OutCodec.dump() |> json_roundtrip()`.

- Спеку, целиком выведенную из общей декларации типа или семейства (`jsonb: Type` без ручных
  частей ниже по ссылкам `{:codec, _}`), сверка проверяла бы генератор, а это тест библиотеки: у
  потребителя она MAY. Ручная часть ниже по ссылке делает сверку обязательной для всей формы.
- Поле `type: :map` сверка не затрагивает: спеки у него нет и переводить в нём нечего
  (`13-repos.md`, «jsonb-нагрузка на read-пути»).
- `json_roundtrip` (`Jason.encode!` → `decode!`) обязателен: только он придаёт дампу ту
  форму, в которой jsonb реально возвращается из БД (строковые ключи, `Decimal` числом или
  строкой, `DateTime` строкой). Без него сверка идёт не с тем, что лежит в колонке.
- Проверка перебирает **весь набор** источников формы
  (всё, что перечисляет пишущий кодек), а не один пример: новый вариант нагрузки без
  объявленного формата обязан валить тест.
- Отдельным тестом — полнота декларации ручных частей: у каждой нагрузки с ручной спекой поля с
  форматируемым Prim (`:uuid` / `:datetime` / `:date` / `:decimal`) объявлены в спеке источника.
  Он даёт понятную ошибку раньше, чем расхождение дампов. Выведенной спеке он не нужен: её
  полноту задаёт спека полей.
- sensitive-поле в сверке исключается из ожидаемого: выведенная спека (`:sensitive`) удаляет ключ.

## Совместимость событий

Каждый агрегат с кодеком событий MUST иметь тест-модуль `use Core.Es.EventCompatCase` — один на
агрегат. Event-sourced агрегат передаётся `aggregate:` — case берёт его кодек; кодек state-stored
агрегата — `event_codec:`. Остальное case берёт из кодека и фасада `Core.Config.codec/0`. Каталог
фикстур, инварианты и правила эволюции — `14-events-outbox.md`, «Golden-фикстуры».

```elixir
# плохо — свой case: его проверки расходятся с кодеком библиотеки молча
use Project.EventCompatCase,
  codec: Project.Codec.Internal,
  family: Delivery.Event

# хорошо — test/project/domain/<bc>/delivery/event_compat_test.exs
defmodule Project.Domain.<BC>.Delivery.EventCompatTest do
  use Core.Es.EventCompatCase,
    event_codec: Project.Domain.<BC>.Delivery.Event.Codec,
    async: true
end

# хорошо — test/project/domain/<bc>/account/event_compat_test.exs
defmodule Project.Domain.<BC>.Account.EventCompatTest do
  use Core.Es.EventCompatCase,
    aggregate: Project.Domain.<BC>.Account,
    async: true
end
```

## Wire-теги событий

Квалификацию тега типом агрегата и уникальность тега на всё приложение
(`app/14-events-outbox.md`, «Wire-тег события») приложение MUST проверять тест-модулем
`use Core.Es.Event.TagsCase` — один на все свои кодеки: `type:` не в snake_case, тег без префикса
`type:`, тег или `type:` двух кодеков валят тест. Кодеки отбираются
`Core.Es.Event.Codec.codec?/1`, а не перечнем; теги кодека — значения `tags:` плюс ключи
`upcasts:`; опции и семантика пропуска — moduledoc `Core.Es.Event.TagsCase`; место теста в
приложении — `deps/core/docs/rules/app/19-testing.md`, «Ратчеты».

Сборка кодека тег с `type:` не сверяет и сверять не может: она видит один кодек, а тег
соседствует с чужими в брокере, в хранилище событий и в странице потока. Почему проверка живёт
в тесте — ADR-0020 (`docs/adr/0020-event-tag-ratchet.md`).

Записанный тег переименовать нельзя (ADR-0010), поэтому исключения адресные —
`except_tags: %{Кодек => ["тег"]}` и `except_types: [Кодек]`; уникальность ими не снимается.
Порядок пополнения списка — `deps/core/docs/rules/app/19-testing.md`, «Ратчеты».

```elixir
# плохо — своя копия сверки: свой отбор модулей и своё представление о префиксе
test "теги событий уникальны" do
  for mod <- codec_modules(), do: assert_prefixed(mod)
end

# хорошо — test/project/es/event_tags_test.exs
defmodule Project.Es.EventTagsTest do
  use Core.Es.Event.TagsCase,
    otp_app: :project,
    async: true
end
```

## Event-sourced агрегат

Решения агрегата тестируются без БД, в `ExUnit.Case, async: true`:

- given — `Core.Es.Aggregate.Test.given(state, results, by:, at:)` от `%Agg{id: id}` (у состояния
  структурой по полям без `default:` — `struct(Agg, id: id)`, `11-domain.md`, «Event-sourced»):
  результаты `decide/2`, версии и `id` событий ставит библиотека; разные авторы — цепочкой вызовов;
- when — `Agg.decide(cmd, state)`;
- then SHOULD — короткая форма результата: `{:ok, [{Mod, payload}]}`, `{:ok, []}`,
  `{:error, %Error{kind: :domain, code: …}}` без `message` / `detail`.

Given из команд через `execute/2` SHOULD NOT: команда не воспроизводит событие удалённого типа,
а тест одной команды начинает зависеть от `decide` другой. Then по `%Es.Event{}` или по
состоянию после команды SHOULD NOT — `id` и `at` событий пришлось бы сверять в каждом тесте.

Применение событий — отдельные тесты `evolve` через `Agg.fold/2`; полноту `evolve` проверяет
сборка репозитория агрегата (`11-domain.md`, «Event-sourced»).

Событие с ПДн-местом после уничтожения ключа несёт `%Core.Es.Personal.Destroyed{}` на каждом
месте, а `new/N` нагрузки его не принимает. Построитель — `Core.Es.Personal.Test.destroyed/2`:
нагрузка или событие из `new/N` с уничтоженным значением на всех местах плана (или в перечисленных;
значение вне места — `ArgumentError`), без БД и хранилища ключей.

- тест `evolve` через `Agg.fold/2` на событии из `destroyed/2` — MUST для каждого события с
  непустым `__es_personal__/0`: упавший `evolve` делает агрегат нечитаемым после уничтожения
  ключа, а сборка и `EventCompatCase` этого не видят;
- тест `decide/2` команды, которой нужно уничтоженное значение, с доменной ошибкой — SHOULD;
  состояние — `given` с черновиком от нагрузки из `destroyed/2`.

```elixir
# плохо — уничтоженное значение руками: встаёт и вне ПДн-места, чего в хранилище не бывает
event = %{event | payload: %{event.payload | recipient_id: %Destroyed{}}}

# хорошо
event = Core.Es.Personal.Test.destroyed(holder_set)
assert %Account{holder: %Destroyed{}} = Account.fold(state, [event])

payload = Core.Es.Personal.Test.destroyed(Event.HolderSet.Payload.new(holder))
state = given(opened, [Event.HolderSet.draft(payload)], by: by, at: at)

assert {:error, %Error{kind: :domain, code: :holder_destroyed}} =
         Account.decide(%Cmd.SetHolder{holder: other, by: by, at: at}, state)
```

Проверяется: `test/core/es/personal/test_test.exs`; образец —
`test/core/es/aggregate/account_test.exs`, `test/core/es/personal/recursive_sealing_test.exs`.

```elixir
# плохо — given командами: тест закрытия зависит от decide открытия и заморозки
{:ok, {_events, state}} = Account.execute(%Account{id: id}, %Cmd.Open{name: name, by: by, at: at})
{:ok, {_events, state}} = Account.execute(state, %Cmd.Freeze{by: by, at: at})

# хорошо
import Core.Es.Aggregate.Test, only: [given: 3]

state = given(%Account{id: id}, [Event.Opened.draft(payload), Event.Frozen.draft()], by: by, at: at)

assert {:ok, [Event.Closed]} = Account.decide(%Cmd.Close{by: by, at: at}, state)
```

Записанные события — `Core.Es.Store.Test.events!(<Aggregate>.Event.Codec, id)`: все события
потока по возрастанию версии, прочитанные из `es_events` мимо репозитория агрегата и загруженные
фасадом с апкастом; нечитаемая строка — `Core.Exc`. Им проверяется **запись** — usecase, процесс
агрегата, фикстура с `append` — на DataCase; решения агрегата проверяются `decide/2` без БД.

```elixir
assert [%Event.Opened{}, %Event.Frozen{}] = Core.Es.Store.Test.events!(Account.Event.Codec, id)
```

### Резерв ключа

Полноту `reservation/1` проверяет сборка модуля ключа, резерв — библиотека (`13-repos.md`, «Резервы
ключей»). Каждый модуль ключа MUST иметь свой тест — на DataCase, записью через репозиторий
агрегата: сборка видит наличие clause `reservation/1`, но не её исход, а каноническую форму
`to_key/1` (`deps/core/docs/rules/app/13-repos.md`, «Уникальность без индекса состояния») не
видит вовсе. Usecase-тест её не ловит: обе стороны сравнения идут через тот же `to_key/1`.
Минимум теста:

- ключ, занятый другим агрегатом, — отказ с `code:` модуля ключа;
- значение, отличающееся от занятого только тем, что снимает `to_key/1` (регистр, пробелы), — тот
  же отказ; `to_key/1` без нормализации — свой ключ. Тест пиннит выбранную форму;
- событие с `:release` освобождает ключ, и он занимается заново;
- `find/2` по занятому значению — `%Agg.ID{}` того агрегата, по свободному — `nil`.

Значение ключа в тесте с `async: true` MUST быть уникальным (`System.unique_integer/1`) — в том
числе в общей обвязке (`ProjectTest.ConnCase`, фикстуры пользователей): литерал делит одну строку
резерва на все async-модули, и соседний тест стоит на ней до конца чужой sandbox-транзакции, то
есть до конца чужого теста. Цена — сериализация async-модулей, а при разном порядке захвата двух
ключей встречное ожидание — deadlock.

```elixir
# плохо — литерал ключа: соседний async-тест с тем же логином ждёт конца этого теста
write!(id, [open("admin")])

# хорошо
login = "user#{System.unique_integer([:positive])}"
write!(id, [open(login)])
assert User.LoginKey.find(User.Login.new!(login), Context.new()) == id
```

```elixir
# плохо — своего теста у модуля ключа нет: usecase сверяет to_key/1 сам с собой
assert {:error, %Error{code: :name_taken}} = Role.Admin.Usecases.create(%{name: name}, context)

# хорошо — test/project/domain/<bc>/role/name_key_test.exs
:ok = @repo.append(created(taken, name), context)

assert {:error, %Error{code: :name_taken}} =
         @repo.append(created(Role.ID.new(), String.upcase(name)), context)

assert Role.NameKey.find(Role.Name.new!(name), context) == taken
```

## Проекции

Каждая проекция MUST иметь тест-модуль `use Core.Es.ProjectionCase` — один на проекцию: он
проверяет на golden-фикстурах событий (`14-events-outbox.md`) норму `clear/0` из
`22-projections.md`, «Объявление», и сам находит таблицы, которые пишет проекция. Проверка, опции
и `async: false` — moduledoc `Core.Es.ProjectionCase`; полноту `project/1` проверяет сборка
проекции (`22-projections.md`, «Объявление»).

```elixir
# плохо — clear/0 проверен вручную: таблица, добавленная в проекцию позже, в перечень не попадёт
test "clear/0 очищает read-модель" do
  :ok = Projection.project(opened)
  :ok = Projection.clear()
  assert DAO.aggregate(Account.Schema, :count) == 0
end

# хорошо — test/project/domain/<bc>/account/projection_case_test.exs
defmodule Project.Domain.<BC>.Account.ProjectionCaseTest do
  use Core.Es.ProjectionCase,
    projection: Project.Domain.<BC>.Account.Projection,
    async: false
end
```

Тот же тест-модуль проверяет нормы ПДн read-модели (`22-projections.md`, «Персональные данные») на
каждой фикстуре события с непустым `__es_personal__/0`:

- `project/1` на уничтоженном варианте (`Core.Es.Personal.Test.destroyed/2`) — в savepoint с
  откатом перед открытым: открытый прошёл, а уничтоженный дал исключение или `{:error, _}` — провал;
- `project/1` на фикстуре, затем на событии уничтожения ключа каждого её субъекта, затем поиск
  открытых строковых wire-значений ПДн-полей в строках таблиц, которые изменил прогон: находка —
  провал с таблицей, колонкой и полем; у `personal: false` поиск идёт сразу после фикстуры.

Событие уничтожения ключа case строит сам, фикстуры у него нет. Поиск видит только строки и только
неизменённое значение: нижний регистр, склейку частей или хеш перед записью он пропустит. Проекцию,
которая так пишет ПДн, SHOULD проверять прямым `project/1` на событии
`Core.Es.Personal.Test.key_destroyed(subject_id, by:, at:)` — оно в той форме, в какой его пишет
`destroy_key/3`.

Путь уничтожения целиком SHOULD проверяться так же, как запись: `Core.Es.Personal.destroy_key/3` →
`run_until_idle` → ReadRepo без ПДн субъекта, на `ProjectTest.DataCase, async: false`. Хелпера
уничтожения в тесте нет: строку ключа и событие откатывает sandbox.

```elixir
# плохо — ПДн склеены перед записью, а прямого теста нет: поиск ProjectionCase склейку не видит
def project(%Delivery.Event.Registered{payload: payload} = event),
  do: insert_row(event, full_name(payload.first_name, payload.last_name))

# хорошо — прямой project/1 на событии уничтожения ключа
:ok = Projection.project(registered)
:ok = Projection.project(Core.Es.Personal.Test.key_destroyed(recipient_id, by: by, at: at))
assert {:ok, %DeliveryList.View{recipient: nil}} = DeliveryList.ReadRepo.get(id, :current, context)

# хорошо — test/project/domain/<bc>/account/client/usecases_test.exs: путь уничтожения целиком
:ok = Account.Client.Usecases.forget(id, context)
assert :ok = Core.Es.Projection.Test.run_until_idle(Project.Domain.<BC>.AccountList.Projection)
assert {:error, %Error{code: :not_found}} = AccountList.ReadRepo.get(id, :current, context)
```

Проверяется: `test/core/es/projection_case_test.exs` — проекция-фикстура, чистящая ПДн, и её
сломанная пара; `test/core/es/personal/projection_test.exs` — путь `destroy_key/3` →
`run_until_idle` и пересборка.

Проекцию SHOULD проверять записью через репозиторий агрегата → прогоном
`Core.Es.Projection.Test.run_until_idle/2` → чтением ReadRepo: так тест видит порядок событий
разных агрегатов, пропуск необъявленных тегов и апкаст. Прогон MUST идти в
`ProjectTest.DataCase, async: false`: блокировка пачки и строка чекпоинта держатся до конца
sandbox-транзакции, и пачка соседнего теста получила бы `{:error, :locked}`.

Прямой вызов `project/1` проекции MAY — в `async: true` на событиях из `Agg.execute/2` или
`events` state-stored агрегата; хелпера сборки событий нет.

```elixir
# плохо — чтение ReadRepo без прогона проекции: таблица пуста
{:ok, {:accepted, id, _version}} = Account.Client.Usecases.open(params, context)
{:ok, view} = Account.ReadRepo.get(id, :current, context)

# плохо — прогон в async: true: пачку проекции держит sandbox-транзакция соседнего теста
use ProjectTest.DataCase,
  async: true

assert :ok = Core.Es.Projection.Test.run_until_idle(Project.Domain.<BC>.Account.Projection)

# хорошо — test/project/domain/<bc>/account/client/usecases_test.exs
use ProjectTest.DataCase,
  async: false

{:ok, {:accepted, id, _version}} = Account.Client.Usecases.open(params, context)
assert :ok = Core.Es.Projection.Test.run_until_idle(Project.Domain.<BC>.Account.Projection)
assert {:ok, %Account.View{status: :open}} = Account.ReadRepo.get(id, :current, context)
```

Usecase с `Projection.awaited/3` тест MUST гонять на тестовом дереве `enabled: false`,
`await: :inline` из `config/test.exs`: без него читателей нет, чекпоинт стоит и ожидание не
дождётся ничего, а с ним ожидание прогоняет проекцию до `:idle` в процессе теста, как
`run_until_idle`, и падает `RuntimeError` на `:locked`, `:outdated` и ошибке пачки. `awaited/4`
без события версии после `:idle` отдаёт `:accepted`: реакцию другого контекста тест
не исполняет (ADR-0080). Такой тест —
тоже `ProjectTest.DataCase, async: false`. Ждать на живом дереве — подняв его своим `start_link`,
правкой отметки или env приложения — потребитель MUST NOT: к ветке неготовой read-модели ведёт
только хелпер библиотеки (ниже). Живое дерево (`await: :poll`) MAY только у тестов самого
ожидания в библиотеке: они проверяют опрос и сигнал чекпоинта, которых у `:inline` нет.

```elixir
# плохо — тестовое дерево без await: :inline: читателей нет, чекпоинт стоит, await не дождётся
config :project, Core.Es.Projection.Supervisor, enabled: false

# хорошо — config/test.exs
config :project, Core.Es.Projection.Supervisor, enabled: false, await: :inline
```

Запрет — на ожидание, а не на значение опции. Тест, который дерева не поднимает и `await/3` не
зовёт, MAY собрать опции с `enabled: true` — а значит и с `await: :poll`, потому что `:inline`
при `enabled: true` даёт `ArgumentError`. Так проверяется ратчет состава `watch_list/0` под
тумблерами (`deps/core/docs/rules/app/19-testing.md`, «Ратчеты»): читателей проекций
`Core.Es.Projection.Supervisor.watch_list/1` отдаёт только при `enabled: true`. Env MUST
возвращаться в `on_exit`.

```elixir
# хорошо — ратчет watch_list/0: дерево не поднято, await/3 не зван, опции идут чистой функции
saved = Application.get_env(:project, Core.Es.Projection.Supervisor)
on_exit(fn -> Application.put_env(:project, Core.Es.Projection.Supervisor, saved) end)
Application.put_env(:project, Core.Es.Projection.Supervisor, enabled: true, await: :poll)

assert %{name: Project.Domain.<BC>.Account.Projection} in ProjectApp.Application.watch_list()
```

### Ветка неготовой read-модели

Ветку `:accepted` usecase с `wait:` — исход `:projection_rebuilding` / `:projection_timeout`
(`22-projections.md`, «Read-after-write»; у HTTP-API — 202,
`deps/core/docs/rules/app/15-web-api.md`) — тест MUST проверять через
`Core.Es.Projection.Test.with_rebuilding/2`. На время блока хелпер переводит отметку дерева на
`await: :poll` и снимает строку чекпоинта, поэтому `await/3` внутри отдаёт
`:projection_rebuilding` сразу, не читая таймаут вызывающего; в `after` он возвращает и отметку, и
строку — со своей позицией, так что следующий `run_until_idle/2` досчитывает события, а не зовёт
`clear/0` и не проигрывает историю заново.

- Тест MUST быть `async: false` и идти в sandbox-транзакции: отметка глобальна для ноды, а
  снятие строки откатывает sandbox. Case-модуль задаёт ярус потребителя.
- Дерево MUST быть тестовым (`enabled: false`): у живого читатели приняли бы снятую строку за
  начало истории и стёрли read-модель через `clear/0`. Живое дерево — `ArgumentError`.
- Отметка общая для ноды: на `await: :poll` внутри блока переходят **все** проекции дерева.
  Ждёт блок несколько проекций — MUST называть все, иначе неназванная уйдёт в опрос до своего
  таймаута.
- Доводить тест до `:projection_timeout` MUST NOT: ветка та же, а цена — полный таймаут
  ожидания реальным временем и `wait:`, подобранный только ради теста. Сам таймаут проверяют
  тесты ожидания в библиотеке.
- Сколько таких тестов держит приложение — `deps/core/docs/rules/app/19-testing.md`, «Event
  sourcing».

```elixir
# плохо — свой `:poll` и короткий `wait:`: тест платит реальным временем
opts = Keyword.put(ProjectApp.Application.projection_opts(), :await, :poll)
:ignore = Core.Es.Projection.Supervisor.start_link(opts)
{:ok, {:accepted, ^id, _version}} = Account.Client.Usecases.freeze(id, version, context, wait: 50)

# хорошо — состояние подставлено на время блока, исход мгновенный
result =
  Core.Es.Projection.Test.with_rebuilding(Project.Domain.<BC>.Account.Projection, fn ->
    Account.Client.Usecases.freeze(id, version, context, wait: 5_000)
  end)

assert {:ok, {:accepted, ^id, %Version{}}} = result
```

## Enum: описания и внешние коды

Описание значений в `@moduledoc` (`11-domain.md`, «Описание значений в `@moduledoc`») приложение
MUST проверять тест-модулем `use Core.Enum.DocsCase` — один на все свои enum: enum без таблицы
значений, не описанное значение и описанное несуществующее валят тест. Enum отбирает
`Core.Enum.enum?/1`, а не перечень; разбор таблицы и опции — moduledoc `Core.Enum.DocsCase`; место
теста в приложении — `deps/core/docs/rules/app/19-testing.md`, «Ратчеты».

```elixir
# плохо — своя копия сверки: у каждого приложения своя регулярка и свой отбор модулей
test "у каждого enum описаны все значения" do
  for mod <- enum_modules(), do: assert_documented(mod)
end

# хорошо — test/project/enum_docs_test.exs
defmodule Project.EnumDocsTest do
  use Core.Enum.DocsCase,
    otp_app: :project,
    async: true
end
```

Enum с `codes:` MUST иметь round-trip по **всем** `values/0`
(`from_code(to_code(value)) == {:ok, value}`) и проверку нескольких известных кодов
против выгрузки источника. Round-trip сам по себе не ловит сдвиг нумерации: он проходит
и на выдуманных кодах, если они согласованы между собой.

У строковых кодов дополнительно проверяется, что совпадение точное (`"weight"` не проходит
за `"WEIGHT"`): молчаливая нормализация регистра свела бы два кода источника в один.

```elixir
test "коды справочника round-trip" do
  for value <- Type.values() do
    assert {:ok, ^value} = Type.from_code(Type.to_code(value))
  end
end

test "известные коды соответствуют справочнику" do
  assert {:ok, :railcar} = Type.from_code(2)
end
```

## Контрактные тесты behaviour

Если у behaviour больше одной боевой реализации (`.Pg` и `.Cached`), общий набор тестов MUST
лежать в `test/support` и прогоняться на **каждой** боевой реализации — иначе фасады расходятся
молча. Специфика реализации (hit/miss кеша, реальная загрузка) остаётся в тестах самой реализации
и в общий набор не переносится.

Тестовые реализации двух видов, и общий набор различает их:

- **мок** (Mox) отвечает тем, что задал тест: общий набор на нём MUST NOT — он проверял бы сам
  себя; верность контракту держит интеграционный тест с боевой реализацией
  (`deps/core/docs/rules/app/19-testing.md`, «Проверка доступа»);
- **дублёр** — своя реализация с поведением (in-memory хранилище, канал без сети): общий набор на
  нём MUST, если набор у behaviour есть, — он ловит расхождение дублёра с боевой реализацией, а
  «дублёр держит контракт адаптера буквально» (`deps/core/docs/rules/app/19-testing.md`,
  «Обвязка `test/support`») без набора держится только ревью (ADR-0052).

```elixir
# плохо — общий набор на моке: проверяет то, что тест сам задал
use ProjectTest.StorageContract,
  impl: ProjectTest.StorageMock

# хорошо — набор на боевой реализации и на дублёре, по модулю теста на каждую
defmodule Project.Storage.S3Test do
  use ProjectTest.StorageContract,
    impl: Project.Storage.S3
end

defmodule ProjectTest.Storage.InMemoryTest do
  use ProjectTest.StorageContract,
    impl: ProjectTest.Storage.InMemory
end
```

```elixir
defmodule ProjectTest.ReadRepoContract do
  defmacro __using__(impl: impl), do: quote(do: @impl_mod unquote(impl))
  # ... общие тесты, работающие через @impl_mod
end
```

### Хранилище ключей

Порт хранилища ключей `Core.Es.Personal.KeyStore` несёт свой контрактный набор в `lib/` —
`use Core.Es.Personal.KeyStoreCase, impl: …`; библиотека гоняет его на встроенной
`Core.Es.Personal.KeyStore.Pg`. Своя реализация порта (`23-personal-data.md`, «Своя реализация
порта») MUST:

- иметь тест-модуль `use Core.Es.Personal.KeyStoreCase, impl: Project.KeyStore`;
- иметь golden своей схемы: шифротекст и материал ключа, записанные литералом, открываются в
  известный текст, индекс фиксированных области и частей — фиксированная строка. Набор схему
  реализации не видит, а смена схемы делает записанное нечитаемым.

Сбой хранилища и откат ключа вместе с транзакцией проверяют тесты самой реализации.

```elixir
# плохо — golden нет: правка формата шифротекста пройдёт набор и сломает чтение истории
defmodule Project.Infra.KeyStoreTest do
  use Core.Es.Personal.KeyStoreCase,
    impl: Project.Infra.KeyStore,
    async: true
end

# хорошо — test/project/infra/key_store_golden_test.exs
test "шифротекст схемы 1 открывается в известный текст" do
  assert {:ok, [{:ok, "\"Иван\""}]} = Project.Infra.KeyStore.open([{@golden_ct, @golden_aad}])
end
```

Проверяется: `test/core/es/personal/key_store/contract_test.exs`,
`test/core/es/personal/key_store/pg_test.exs`, describe «golden схемы 1».

## `constraint_errors`

Маппинг DB-ограничения в доменный код — декларация, которая при расхождении с `changeset/2`
не падает: наружу уходит прикладной `%Error{kind: :app, code: :write_failed}` (500 и лог)
вместо доменного кода с текстом для клиента. Поэтому приложение MUST иметь тест-модуль
`use Core.Repo.ConstraintErrorsCase` — один на все свои репозитории. Он сверяет:

1. каждый ключ `constraint_errors` объявлен в `changeset/2` (сверка по `error_type`, не по типу
   ограничения — `foreign_key_constraint/3` пишет `:foreign`);
2. каждое ограничение `changeset/2` покрыто маппингом;
3. имена ограничений (`unique_constraint(name:)`, ключи `children:`) существуют в БД —
   `pg_constraint` плюс имена индексов, `unique_index` строки в `pg_constraint` не создаёт;
4. каждый FK дочерней таблицы, кроме колонки `fk:` на сам агрегат, покрыт маппингом;
5. read-репозиторий (без `insert` / `update` / `save`) `constraint_errors` не объявляет: маппинг
   срабатывает только на записи, а read-контракт не пишет, даже если читает каноническую схему
   с `changeset/2` (`13-repos.md`).

Источник списка репозиториев — модули `otp_app:` со сгенерированными `__constraint_errors__/0`
(есть у каждого `use Core.Repo.Pg`) и `__children_constraint_errors__/0`
(`use Core.Repo.Pg.StateStored`), а не ручной перечень: новый репозиторий попадает под проверку
сам. Опции и границы проверки — moduledoc `Core.Repo.ConstraintErrorsCase`; место теста в
приложении — `deps/core/docs/rules/app/19-testing.md`, «Ратчеты».

```elixir
# плохо — своя копия сверки: у каждого приложения расходится с тем, что генерирует библиотека
test "каждый маппинг constraint_errors объявлен в changeset/2" do
  for repo <- write_repos(), do: assert_declared(repo)
end

# хорошо — test/project/repo/constraint_errors_test.exs
defmodule Project.Repo.ConstraintErrorsTest do
  use Core.Repo.ConstraintErrorsCase,
    otp_app: :project,
    async: true
end
```

## ACL

Каждый actor-репозиторий с `default_filters` под роль MUST иметь **negative**-тест: сущность
чужого владельца недоступна (`{:error, %Error{kind: :domain, code: :not_found}}`), а не «просто
не появилась в списке». Позитивный тест доступа сам по себе не доказывает, что фильтр работает.

## Время

Домен получает момент времени аргументом (`at`), а не читает часы внутри: `Es.Event.At.from(at)`,
`CreatedAt.from(at)`. `*.now()` вызывается на границе (usecase, воркер, OTP) — там его можно
подменить в тесте, передав явный `at`.

Тест MUST NOT зависеть от реального «сейчас»: сравнения дат — с зафиксированным значением,
переданным в конструктор или остановленным `Core.Clock.Test.freeze/1`.

Доменное время (`11-domain.md`, «Доменное время (`Core.Clock`)») тест останавливает и сдвигает
через `Core.Clock.Test`, когда момент нельзя передать аргументом: история с истечением срока
через usecase или HTTP. Подключение — `config :core, clock: Core.Clock.Test` в `config/test.exs` и
`:ok = Core.Clock.Test.start()` в `test/test_helper.exs`. Без строки конфигурации `start/0`
отказывает (`ArgumentError`), молчаливого фолбэка на системные часы нет.

- `freeze/1` останавливает время процесса теста, `advance/1` сдвигает остановленное на `Duration`
  или keyword `DateTime.shift/2`; `advance/1` без `freeze/1` — `ArgumentError`.
- Время владельца видят процессы с ним в `$callers` (`Task`, `Core.Outbox.Test.Reactor`) — без
  настройки, поэтому тест остаётся `async: true`. Процессу вне `$callers` (подписчик, `GenServer`)
  время MUST открывать `allow/2`, а не глобальный режим.
- Глобальный режим `global/0` — только при `async: false`: время теста видят все процессы VM.
  Вызов `global/0` MUST сопровождаться возвратом `on_exit(&Core.Clock.Test.private/0)`: уборка
  видна в тесте, а не держится на выходе его процесса.
- Время записей outbox, аренды и метрики идут по реальному времени: сравнивать их с остановленным
  «сейчас» MUST NOT. Время зависимостей вне `:core` (Oban и прочие) остановку тоже не видит.

```elixir
# плохо — срок проверяется ожиданием реального времени
{:ok, code} = Login.request_code(phone, context)
Process.sleep(:timer.minutes(5))

# хорошо — время теста остановлено и сдвинуто за срок
:ok = Core.Clock.Test.freeze(~U[2026-03-01 10:00:00Z])
{:ok, code} = Login.request_code(phone, context)
:ok = Core.Clock.Test.advance(minute: 5, second: 1)
assert {:error, %Error{code: :code_expired}} = Login.confirm(phone, code, context)
```

Проверяется: `test/core/clock_test.exs`.

## Процессы

- `Ecto.Adapters.SQL.Sandbox.allow(DAO, self(), pid)` для порождённых процессов, pid которых тест
  знает до их первого запроса.
- Процесс, который стартует внутри вызова (процесс агрегата на id при `{Agg.Process, enabled:
  true}`), тест MUST вести в shared mode sandbox — `async: false` на `ProjectTest.DataCase`
  (`start_owner!(shared: not async)`), без `allow` и `$callers`: pid появляется посреди вызова,
  который уже ждёт его запроса, и поставить `allow` некому.
- Циклы OTP проверять синхронным `run_once/1` (`Poller` / `Cleaner`), а не `sleep`
  в ожидании таймера.
- Именованный синглтон и глобальный конфиг — `async: false` с уборкой в `on_exit`
  («Case-модули»).
- Usecase с `Agg.Process.execute` тест потребителя SHOULD гонять на `{Agg.Process, enabled: false}`
  из дерева тестового окружения: команда идёт в процессе теста и в его sandbox, как вызов
  репозитория, без `allow`. Отметка старта глобальна — дерево ставит её один раз на прогон, а не
  тест.
- Устройство самих процессов — `17-otp-concurrency.md`.

```elixir
# плохо — процесс агрегата убран из тестового дерева: execute падает RuntimeError «не запущен»
children =
  [
    Project.Infra.DAO
    | if(
        test?,
        do: [],
        else: [{Account.Process, enabled: true}]
      )
  ]

# хорошо — дерево одно, config/test.exs выключает процесс: команда идёт в процессе теста
children = [Project.Infra.DAO, {Account.Process, Application.fetch_env!(:project, Account.Process)}]
config :project, Account.Process, enabled: false
```

```elixir
# плохо — allow на дерево: процесс на id стартует внутри execute под DynamicSupervisor, allow его
# не касается, и запрос процесса падает DBConnection.OwnershipError
{:ok, tree} = start_supervised({Account.Process, enabled: true})
Ecto.Adapters.SQL.Sandbox.allow(DAO, self(), tree)

# хорошо — async: false: ProjectTest.DataCase ставит shared mode, соединение теста видят все процессы
use ProjectTest.DataCase,
  async: false
{:ok, _tree} = start_supervised({Account.Process, enabled: true})
```

## Доставка outbox

Цепочку «команда → outbox → подписчик» тест MUST проверять дублёром доставки `Core.Outbox.Test`,
а не вызовом `on_message` своим кодом: дублёр ведёт сообщение тем же шагом обработки, что
`Core.PubSub.MqSubscriberReliable`, и `filter`, `{:skip, _}`, `{:reject, _}`, декод тела и
перехват исключения ведут себя как в проде. Сетевой путь — поллер, reader, `commit`, backoff —
дублёр не проходит: его держат тесты под тегом брокера («Внешние зависимости»). Почему дублёр, а не
брокер в памяти, — ADR-0082 (`docs/adr/0082-outbox-delivery-test-double.md`).

- Подписчики дублёра — тот же список keyword, что получает дерево подписчиков приложения
  (`deps/core/docs/rules/app/19-testing.md`, «Доставка outbox»).
- Детерминированный тест — `drain/2`: один проход на вызов, звено цепочки реакций — вызов.
- Тест через HTTP, где запрос ждёт проекцию реакции, — реактор `Core.Outbox.Test.Reactor` через
  `start_supervised`, и перед проверками MUST `settle/2`: без него проверка читает состояние
  посреди цепочки. Реактор видит sandbox теста по `$callers`, `allow` не нужен, тест остаётся
  `async: true`.
- Мёртвое письмо валит `settle/2`. `dead_letters: :allow` MAY только в тесте выброса в DLQ —
  отказа без повторов или исчерпания попыток, и письма тогда MUST проверяться `dead_letters/1`:
  иначе потеря сообщения проходит тихо.

```elixir
# плохо — обработчик вызван своим кодом: filter, декод тела и перехват исключения — мимо
:ok = Project.<Component>.on_message(event, nil, Core.Context.new())

# хорошо — запись через usecase, доставка тем же списком подписчиков, что у дерева
{:ok, {:accepted, id, _version}} = <Aggregate>.Client.Usecases.open(attrs, context)
:ok = Core.Outbox.Test.drain(Project.<Component>.subscribers())

# хорошо — тест через HTTP: реактор гонит цепочку, пока запрос ждёт проекцию реакции
reactor = start_supervised!({Core.Outbox.Test.Reactor, subscribers: Project.<Component>.subscribers()})
conn = post(conn, ~p"/api/v1/orders", attrs)
:ok = Core.Outbox.Test.settle(reactor)

# плохо — письма разрешены, но не проверены: отказ любого подписчика проходит тихо
:ok = Core.Outbox.Test.settle(reactor, dead_letters: :allow)

# хорошо — тест отказа без повторов проверяет само письмо
:ok = Core.Outbox.Test.settle(reactor, dead_letters: :allow)
assert [%Core.Outbox.Test.DeadLetter{reason: :rejected}] = Core.Outbox.Test.dead_letters(reactor)
```

## Чувствительные данные

Проверка «секрет не утекает» (`refute inspect(...) =~ plaintext`) требует, чтобы Prim был
объявлен в `lib` или в `test/support`: протоколы консолидируются до старта тестов, и
`@derive Inspect` у модуля, объявленного внутри тест-файла, не действует. Чек-лист —
`12-errors.md`.

## Внешние зависимости

- Тесты, которым нужен живой брокер или хранилище, — под тегом, исключённым по умолчанию
  в `test/test_helper.exs`, и гоняются явно. В библиотеке это `:rabbit_stream`
  (`make test-stream`) и `:kafka` (`make test-kafka`), инфраструктура поднимается
  `make infra-up`.
- Конфигурационный контракт (`Core.Config`) проверяется отдельно, `test/core/config_test.exs`:
  такие тесты правят app env целиком, поэтому `async: false` с восстановлением в `on_exit`.

## Связанные правила

- Репозитории и Sandbox — `13-repos.md`
- События и идемпотентность — `14-events-outbox.md`
- Кеш и контрактные тесты фасадов — `deps/core/docs/rules/app/16-caching.md`
- OTP — `17-otp-concurrency.md`
- Обвязка и ратчеты приложения — `deps/core/docs/rules/app/19-testing.md`
