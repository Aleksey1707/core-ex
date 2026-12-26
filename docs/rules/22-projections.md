# Проекции

- **Область.** `lib/core/es/projection.ex`, `lib/core/es/projection/**`; у потребителя — модули
  `use Core.Es.Projection`, таблицы их read-моделей, ReadRepo над ними и алерты проекций.
- **Читать перед.** Новой проекцией; правкой `project/1`, `clear/0`, `events:`, `version:` или
  таблиц read-модели; ПДн в read-модели; деревом проекций в приложении; удалением проекции;
  выбором между проекцией и подписчиком брокера; алертами проекций.
- **Словарь.** Плейсхолдеры и модальность — `00-index.md`.

## Объявление

Проекция — модуль `use Core.Es.Projection`, один на read-модель: `<ReadModel>.Projection` лежит в
каталоге read-модели рядом с её View и ReadRepo и пишет её таблицы сама
(`deps/core/docs/rules/app/13-repos.md`, «Проекции read-модели»). Она строит read-модель из событий
хранилища агрегатов обоих видов в порядке глобальной позиции и пишет чекпоинт в той же транзакции
пачки (ADR-0009). Перечень опций, шагов пачки и исходов — moduledoc `Core.Es.Projection`.

- `name:` SHOULD называть read-модель (`"account_list"` у `AccountList.Projection`): имя чекпоинта
  в метриках и логах тогда указывает на таблицы, которые проекция пишет.
- `name:` MUST NOT меняться: строка чекпоинта привязана к имени, другое имя — новая проекция,
  которая стартует с начала истории.
- `events:` — модули событий `<Aggregate>.Event.<Name>` и семейства `<Aggregate>.Event`, вперемешку;
  семейство — все модули событий его кодека. Кодек события — `codec:` его семейства (`family:`
  события, `11-domain.md`, «Es.Event»), а не модуль по имени: переименование кодека проекцию не
  ломает. Тег, известный кодеку, но не объявленный, пачка пропускает, поэтому события, которые
  проекции не нужны, объявлять SHOULD NOT.
- Проекция, которой нужно каждое событие агрегата, SHOULD объявлять его семейство: новое событие
  семейства без clause `project/1` сборка замечает, а перечень модулей его молча пропустил бы.
  Семейство ради краткости, когда часть событий не нужна, — MUST NOT: пустые clauses `:ok` — тот же
  catch-all, только по одному на событие (ADR-0088).
- Голова `project/1` MUST матчить модуль события, catch-all — MUST NOT: событие без клаузы падает
  и откатывает пачку, а catch-all пропустил бы его молча, сдвинув чекпоинт.
- `clear/0` MUST очищать каждую таблицу, которую пишет `project/1`: пачка зовёт его при старте с
  начала истории, и забытая таблица сохранит строки прошлого прогона.
- Событие с непустым ПДн-планом (`__es_personal__/0`) в `events:` MUST сопровождаться событием
  уничтожения ключа в `events:` или опцией `personal: false` — «Персональные данные». Места
  считаются рекурсивно: событие только с вложенными ПДн-местами тоже персональное.

Проверяется: `CompileError` в `use Core.Es.Projection` — нет `project/1` или `clear/0`; в
`events:` не событие, событие вместе со своим семейством, семейство, чей `codec:` не кодек этого
семейства, событие, чей `family:` не семейство, событие, у семейства которого `codec:` не найден,
не кодек или кодек другого семейства, событие вне `tags:` кодека;
событие с непустым ПДн-планом без события уничтожения ключа и без `personal: false` или с обоими;
предупреждение при сборке на строке `use Core.Es.Projection` — у `project/1` нет clause модуля
`events:` или опечатка в поле нагрузки без паттерна `%Payload{}` (`make consumer-check`);
`use Core.Es.ProjectionCase` — `clear/0` очищает каждую таблицу, которую `project/1` пишет на
golden-фикстурах.

```elixir
# плохо — catch-all: событие без clause теряется молча, сдвигая чекпоинт
use Core.Es.Projection,
  name: "account_list",
  events: [Account.Event]

def project(_event), do: :ok

# плохо — имя из модуля: переименование модуля молча стартует проекцию с начала истории
use Core.Es.Projection,
  name: inspect(__MODULE__),
  events: [Account.Event.Opened, Account.Event.Closed]

# хорошо — проекции нужна часть событий
use Core.Es.Projection,
  name: "account_list",
  events: [Account.Event.Opened, Account.Event.Closed]

@impl true
def project(%Account.Event.Opened{} = event), do: insert_row(event)
def project(%Account.Event.Closed{} = event), do: close_row(event)

@impl true
def clear do
  {_count, nil} = DAO.delete_all(AccountList.Schema)
  :ok
end

# хорошо — проекции нужно каждое событие агрегата: clause `project/1` на каждый модуль семейства
# и на `KeyDestroyed` — ПДн субъекта чистятся по уничтожению ключа
use Core.Es.Projection,
  name: "account_history",
  events: [Account.Event, Core.Es.Personal.Event.KeyDestroyed]
```

## Read-модель

- Проекция MUST NOT иметь внешних эффектов — Oban, HTTP, кеш, публикация в брокер: историю через
  проекцию прогоняют заново, и эффект повторился бы на каждом событии. Реакция с внешним
  эффектом — подписчик брокера (`14-events-outbox.md`, «Идемпотентность потребителей»).
- Таблицу read-модели MUST писать ровно одна проекция — в `project/1` и `clear/0`: `clear/0`
  соседней проекции стёр бы чужие строки, а usecase или воркер, пишущий в таблицу, разошёлся бы
  с историей.
- Чтение таблиц чужой read-модели своего контекста (join, подзапрос) и таблиц другого
  контекста — `deps/core/docs/rules/app/13-repos.md`, «Read-модель».
- Таблицы read-модели MUST лежать в той же базе, что `es_events`: read-модель и чекпоинт пишет одна
  транзакция (ADR-0009). Read-модель в другом сервисе — интеграция через брокер.

```elixir
# плохо — уведомление из проекции: пересборка разошлёт его заново по всей истории
def project(%Account.Event.Closed{} = event) do
  {:ok, _job} = Oban.insert(Notify.new(%{account_id: dump(event.aggregate_id)}))
  close_row(event)
end

# плохо — таблицу AccountList пишет и DeliveryList.Projection: её clear/0 сотрёт чужие строки
def project(%Delivery.Event.Registered{} = event),
  do: DAO.insert_all(AccountList.Schema, rows(event))

# плохо — read-модель в другой базе: строки и чекпоинт пишут разные транзакции
def project(%Account.Event.Opened{} = event),
  do: ReportsRepo.insert_all(AccountList.Schema, rows(event))

# хорошо — проекция пишет только свою таблицу в DAO, уведомление шлёт подписчик брокера
def project(%Account.Event.Closed{} = event), do: close_row(event)
```

## Персональные данные

Событие с непустым ПДн-планом (`__es_personal__/0`) несёт ПДн субъекта (`23-personal-data.md`).
После уничтожения ключа события грузятся с `%Core.Es.Personal.Destroyed{}` на каждом ПДн-месте, но
строку, записанную раньше, проекция сама не перечитывает: об уничтожении она узнаёт из события
уничтожения ключа `Core.Es.Personal.Event.KeyDestroyed`, которое операция уничтожения пишет в поток
субъекта `"core.subject"` (ADR-0079).

- Проекция, у события из `events:` которой непустой ПДн-план, MUST объявить
  `Core.Es.Personal.Event.KeyDestroyed` в `events:` или указать `personal: false`; ни того, ни
  другого или оба сразу — `CompileError`. Пачка тогда читает и поток субъекта, а `await/3`
  получает clause на него (moduledoc `Core.Es.Projection`, «Персональные данные»).
- `personal: false` MUST NOT стоять у read-модели, которая пишет ПДн-значение как есть или
  производным от него: событие уничтожения ключа до неё не дойдёт, а поиск `ProjectionCase`
  производное значение не видит.
- Таблица с ПДн MUST хранить рядом с ними идентификатор субъекта: событие уничтожения ключа
  называет только субъекта (`aggregate_id` — `Core.Es.Personal.SubjectID`), и без него строку не
  найти.
- По событию уничтожения ключа в read-модели MUST NOT оставаться открытого ПДн-значения субъекта;
  удалить строку или занулить колонки — решает автор проекции.
- На `%Destroyed{}` в `project/1`, в том числе при пересборке, MUST писаться не ПДн-значение.
  Заглушка, неотличимая от настоящего значения («Скрыто» в колонке имени), — SHOULD NOT: читатель
  read-модели примет её за данные.

Отставание read-модели от уничтожения ключа равно отставанию проекции: застрявшую пачку ловит
алерт `EsProjectionRetrying` («Эксплуатация»). Пересборка ПДн не открывает: события до уничтожения
грузятся с `%Destroyed{}`, а событие уничтожения ключа стоит в истории на своём месте.

Проверяется: `CompileError` в `use Core.Es.Projection`; `use Core.Es.ProjectionCase` — `project/1`
на уничтоженном значении и открытые ПДн после события уничтожения ключа (`19-testing.md`,
«Проекции»).

```elixir
# плохо — строка без идентификатора субъекта: по событию уничтожения ключа её не найти
def project(%Delivery.Event.Registered{payload: payload} = event),
  do: insert_row(event.aggregate_id, InCodec.dump(payload.recipient))

# плохо — заглушка на уничтоженном значении: читатель примет её за имя получателя
defp recipient(%Core.Es.Personal.Destroyed{}), do: "Скрыто"

# хорошо — субъект рядом с ПДн, на %Destroyed{} — NULL, чистка по событию уничтожения ключа
use Core.Es.Projection,
  name: "delivery_list",
  events: [Delivery.Event.Registered, Core.Es.Personal.Event.KeyDestroyed]

@impl true
def project(%Delivery.Event.Registered{payload: payload} = event),
  do: insert_row(event.aggregate_id, payload.recipient_id, recipient(payload.recipient))

def project(%Core.Es.Personal.Event.KeyDestroyed{aggregate_id: subject}),
  do: clear_recipient(InCodec.dump(subject))

defp recipient(%Core.Es.Personal.Destroyed{}), do: nil
defp recipient(%Delivery.Recipient{} = recipient), do: InCodec.dump(recipient)
```

## Дерево

Проекции приложения MUST стоять в одном `Core.Es.Projection.Supervisor` со всем списком: дубль
`name:` виден только в полном списке, а второе дерево на ноде не стартует. Дерево ставится на всех
нодах — пачки одной проекции разводит её блокировка. Опции и цикл читателя — moduledoc
`Core.Es.Projection.Supervisor` и `Core.Es.Projection.Reader`; config и env библиотека не читает.

- `enabled: false` и пустой `projections:` — `:ignore` с `info`: приложение стартует без дерева.
- `Core.Es.Projection.Supervisor.watch_list/1` принимает те же опции, что и дерево
  (`17-otp-concurrency.md`, «Дерево процессов»).
- `notifications:` — сигнал чекпоинта между нодами: `true` (по умолчанию) — слушатель на
  соединении из `repo.config()`, keyword — опции соединения поверх `repo.config()`, `false` — ни
  слушателя, ни `NOTIFY` пачек ноды. `NOTIFY` пачки берёт на commit общую на кластер блокировку
  и без слушателей (ADR-0013).
- За pgbouncer в transaction mode `notifications: true` MUST NOT: `LISTEN` через пулер
  уведомлений не получает, и ожидание молча сводится к шагам. Слушателю нужен keyword с прямым
  хостом базы — опции соединения поверх `repo.config()`.
- Нода держит по соединению слушателя на каждый различный `repo:` проекций; нода с
  `enabled: false` соединений не открывает.

Env-ключи `ES_PROJECTIONS_*` и их чтение в `config/runtime.exs`, сборка списка и опций одной
функцией приложения, выбор `notifications:` и расчёт лимита соединений —
`deps/core/docs/rules/app/17-otp-concurrency.md`, «Проекции и процессы агрегата».

Проверяется: `ArgumentError` в `Core.Es.Projection.Supervisor.start_link/1` — модуль без
`use Core.Es.Projection`, дубль `name:`; второе дерево на ноде — отказ старта.

```elixir
# плохо — слушатель за pgbouncer в transaction mode: LISTEN через пулер уведомлений не получает
notifications: true

# хорошо — слушатель в обход пулера, прочее — из repo.config()
notifications: [hostname: System.fetch_env!("DB_DIRECT_HOST"), port: 5432]
```

## Read-after-write

Когда вызывающий сразу после команды читает read-модель, изменяющий usecase после commit ждёт
проекцию — `Projection.awaited(Agg, %Agg.ID{} = aggregate_id, wait)` у модуля своей проекции.
Цель — последнее событие потока агрегата на момент вызова; `Agg` — владелец потока, которого
называет `aggregate:` семейства событий: event-sourced агрегат, state-stored сущность или
`Core.Es.Personal`. `awaited/3` генерирует `use Core.Es.Projection` — clause на каждый агрегат,
чьи события есть в `events:`: агрегат не из `events:`, ID другого агрегата и невозможная clause
по результату — предупреждение при сборке. Два владельца потока с общим ID в `events:`
собираются: clauses различаются агрегатом.
Исходы, опрос и режим `:inline` тестового дерева — moduledoc `Core.Es.Projection`, «Ожидание»;
место вызова — после commit, вне `Transact.run` (`20-agreements.md`, CQS); тест —
`19-testing.md`, «Проекции». Реализацию `Core.Es.Projection.Await.run/6` (`@doc false`) звать
MUST NOT: модуль проекции и тип агрегата в ней — параметры, и сборка не сверяет ни агрегат, ни ID.

Готовность ждать задаёт вызывающий, а ждёт usecase: проекция — внутреннее устройство контекста и
непубличная роль, так что web и другой контекст её не видят. Изменяющий usecase
event-sourced агрегата принимает `wait: :none | pos_integer()` — не ждать или ждать не дольше
стольких мс, по умолчанию `:none` — и после commit, вне транзакции, зовёт `awaited/3` литерально:
`awaited` — документированный путь команды, `await/3` остаётся для read-пути и тестов.
Рукописная копия хелпера ожидания (`defp awaited/2` с разбором исходов) MUST NOT: та же политика
уже сгенерирована, и копия разойдётся с ней при правке кодов.
Ключ в схеме опций usecase (`20-agreements.md`, «Схема опций функции») —
`Core.Es.Projection.wait_option/0`; своё описание ключа MUST NOT: копия расходится с контрактом.
Возвраты по `wait:` — `deps/core/docs/rules/app/10-architecture.md`, «Usecases»; HTTP-граница
выводит `wait:` из `Prefer` клиента — `deps/core/docs/rules/app/15-web-api.md`, «Ожидание
проекции»; почему ждёт usecase — ADR-0039. Вызывающий, который после записи читает read-модель,
передаёт `wait:`, а который не читает — не передаёт; вида вызывающего (web, воркер, подписчик,
mix-таска) правило не различает.

Ответить итогом реакции другого контекста MAY только тот usecase, который знает версию её события
по модели агрегата: следующее событие после его записи пишет только реакция. Такой usecase ждёт
событие этой версии — `Projection.awaited(Agg, %Agg.ID{} = id, %Core.Version{} = version, wait)`,
в том числе ещё не записанное. Условия — те же, что у `awaited/3`: только по `wait:`, после
commit, литеральный вызов, ID сужен. Реакция не успела — тот же исход `:accepted`: отличить
медленную реакцию от упавшей ожидание не может, это показывает трейс (ADR-0080).

Тот же `wait:` MAY принимать метод экспортированного `ReadRepo`, который зовёт другой контекст:
реакция на событие агрегата читает его read-модель только через экспортированный `ReadRepo`, и
ждать проекцию до чтения может только сам метод. Проверки доступа у `ReadRepo` нет — её сделал
usecase вызывающего (`deps/core/docs/rules/app/13-repos.md`, «Read-модель»; ADR-0123). Метод ждёт
**до** чтения литеральным `Projection.await/3`; не дождался — `{:error, %Error{}}` с кодом ожидания:
записи у метода нет, отдавать успехом нечего, а реакция по ошибке повторяет сообщение. Ожидание —
чтение, и CQS запрос не нарушает.

`:projected` читает представление тем же запросом, что отдаёт его актору (`get` актора или общий
`<Aggregate>.Usecases.get`), а не ReadRepo напрямую: проверка доступа на чтение и ACL-фильтр
актора — те же, что у чтения. Отказ чтения после commit — исход `:accepted`: запись применена.
Создание и upsert отдают представление, как команда. Удаление представление не отдаёт — его
исходы `{id, version}` (ADR-0055); пакетная команда с пустым пакетом ничего не пишет и не ждёт —
`:unchanged`
(`deps/core/docs/rules/app/10-architecture.md`, «Usecases»).

Read-модель, чьё View отдаётся после `await`, не кешируется
(`deps/core/docs/rules/app/16-caching.md`, «Когда кешировать»): инвалидация кеша идёт через
очередь и брокер и не обязана опережать ожидание. Разрешённый способ кешировать read-модель на
проекции — `await:` топика инвалидатора (`deps/core/docs/rules/app/16-caching.md», «Инвалидатор»):
инвалидация ждёт чекпоинт проекции и только потом гасит кеш. Это ожидание инвалидатора, а не
`wait:` команды: команда по-прежнему не ждёт проекцию, чью строку отдаёт кеш.

- ID на месте вызова MUST быть сужен до `%Agg.ID{}` — паттерном в голове функции с вызовом или в
  `with`: ID из параметра без сужения сборка не сверяет, и ловится только агрегат не из `events:`.
- Хелпер, который зовёт `projection.awaited(agg, id, wait)` или `projection.await(agg, id, timeout)`
  через модуль-переменную, MUST NOT: сборка не проверяет ни агрегат, ни ID.

Проверяется: предупреждение при сборке вызывающего — агрегат не из `events:`, ID другого агрегата,
невозможная clause по результату `awaited/3` и `awaited/4`, у публичных `await/3` и `await/4` — те
же проверки, версия не `%Core.Version{}` (`make consumer-check`).

Сломанный быстрый путь ожидания — `LISTEN` через пулер, `notifications: false` на одной из
нескольких нод — ошибкой не виден: ожидание доходит шагами страховки (ADR-0013). Слушатель ноды,
который не получает сигнал, пока кластер его шлёт, ловит алерт `EsProjectionSignalLost`
(«Эксплуатация», ADR-0028). Медленное ожидание SHOULD разбирать по `duration`
`[:es, :projection, :await]`: держится на уровне шагов `await_min_ms:` … `await_max_ms:`, а не
пачки, — сигнал чекпоинта не доходит.

```text
# плохо — медиана ожидания кратна шагам страховки, а пачки короче: сигнала нет, ответ даёт шаг
# хорошо — медиана ожидания на уровне длительности пачки: ответ даёт сигнал
histogram_quantile(0.5, sum by (le, projection)
  (rate(project_prom_ex_es_projection_await_duration_milliseconds_bucket[5m])))
```

`:projection_timeout` и `:projection_rebuilding` — не отказ команды: запись уже закоммичена.
Повтор команды по ним MUST NOT — команда исполнится второй раз; `awaited/3` и `awaited/4` сводят
оба исхода к `:accepted`, и usecase с `wait:` MUST отдавать по ним успех записи без
представления — `{:accepted, id, version}`, а не ошибку.

```elixir
# хорошо — Account.ReadRepo, его зовёт реакция другого контекста: ждёт до чтения
@opts_schema [wait: Core.Es.Projection.wait_option()]
@doc """
Счёт по `id`; `wait:` — дождаться проекции до чтения.

## Опции

#{Core.Options.docs(@opts_schema)}
"""
def get(%Account.ID{} = id, %Context{} = context, opts \\ []) do
  with :ok <- awaited_read(id, Keyword.fetch!(opts, :wait)),
       do: @read_repo.get(id, :current, context)
end

defp awaited_read(%Account.ID{}, :none), do: :ok
defp awaited_read(%Account.ID{} = id, timeout) when is_integer(timeout),
  do: Account.Projection.await(Account, id, timeout)
```

```elixir
# плохо — повтор команды по таймауту ожидания: запись уже закоммичена
with {:error, %Error{code: :projection_timeout}} <- open_and_await(id, params, context),
     do: open_and_await(id, params, context)

# плохо — реализация ожидания мимо awaited/3: ID другого агрегата сборка не видит
Core.Es.Projection.Await.run(projection, projection.__es_projection__(), "account", order_id, :current, 5_000)

# плохо — ожидание без `wait:`: вызывающий, которому read-модель не нужна, платит ожиданием
with {:ok, version} <- write(id, expected, context),
     :ok <- Account.Projection.await(Account, id, 5_000),
     do: {:ok, version}

# плохо — рукописная копия политики ожидания: та же логика, что у сгенерированного awaited/3
defp awaited(%Account.ID{}, :none), do: :accepted

defp awaited(%Account.ID{} = id, timeout) when is_integer(timeout) do
  case Account.Projection.await(Account, id, timeout) do
    :ok -> :projected
    {:error, %Error{code: code}} when code in ~w(projection_timeout projection_rebuilding)a -> :accepted
  end
end

# плохо — ID параметром defp без сужения: ID другого агрегата сборка не видит
defp awaited_for(id, wait), do: Account.Projection.awaited(Account, id, wait)

# плохо — своё описание ключа: копия расходится с контрактом (`wait: 0` проходит)
@opts_schema [wait: [type: {:or, [{:in, [:none]}, :non_neg_integer]}, default: :none, doc: "…"]]

# хорошо — после commit ждёт по `wait:` (ключ — `wait_option/0`), ID сужен в голове функции,
# исход ожидания — не ошибка
with {:ok, version} <- write(id, expected, context) do
  case Account.Projection.awaited(Account, id, Keyword.fetch!(opts, :wait)) do
    :projected -> projected(id, version, context)
    :accepted -> {:ok, {:accepted, id, version}}
  end
end

defp projected(%Account.ID{} = id, version, context) do
  case Account.Usecases.get(id, context) do
    {:ok, view} -> {:ok, {:projected, view}}
    {:error, _} -> {:ok, {:accepted, id, version}}
  end
end
```

## Версия и пересборка

Подъём `version:` пересобирает проекцию на месте: первая пачка новой версии очищает read-модель
через `clear/0` и возвращает чекпоинт в начало, следующие пачки прогоняют историю заново; пачка
старого кода получает `:outdated` и событий не читает (ADR-0011). Пока чекпоинт ниже цели
пересборки, read-модель неполна; достижение цели — `info` «цель пересборки достигнута».

- `version:` MUST подниматься, если правка меняет read-модель уже обработанных событий:
  - `project/1` даёт для них другой результат;
  - в `events:` добавлен модуль, события которого уже есть в истории;
  - из `events:` удалён модуль, чьи строки остались в read-модели.
- Новый, ещё не записанный модуль события (в том числе модуль, добавленный в кодек семейства из
  `events:`) и рефакторинг без смены результата `version:`
  SHOULD NOT менять: пересборка не бесплатна и видна пользователю неполной read-моделью.
- `version:` MUST NOT понижаться: строку с версией выше пачка не перезаписывает, и проекция стоит
  в `:outdated`. Откат выкладки — новый коммит со старой логикой и `version:` выше текущей.
- Миграция таблиц read-модели при пересборке на месте MUST быть расширяющей — новая таблица,
  nullable-колонка, колонка с default: миграция идёт до смены кода, и старые ноды ещё пишут и
  читают эти таблицы. Несовместимая — новая проекция («Новая проекция»); сужение схемы —
  отдельной выкладкой после пересборки.

```elixir
# плохо — project/1 стал писать статус, версия прежняя: у строк обработанных событий статуса нет
use Core.Es.Projection,
  name: "account_list",
  events: [Account.Event.Opened, Account.Event.Closed],
  version: 1

def project(%Account.Event.Opened{} = event), do: insert_row(event, status: :open)

# плохо — несовместимая миграция: старые ноды до смены кода пишут и читают колонку name
rename table(:account_list), :name, to: :title

# хорошо — версия поднята, миграция расширяющая
use Core.Es.Projection,
  name: "account_list",
  events: [Account.Event.Opened, Account.Event.Closed],
  version: 2

alter table(:account_list) do
  add :status, :string
end

# плохо — версия поднята за переименование хелпера: результат прежний, read-модель неполна зря
version: 3

# плохо — откат выкладки понижением: строку версии 2 пачка не перезапишет, проекция в :outdated
version: 1

# хорошо — откат новым коммитом: логика версии 1, версия выше текущей
version: 3
```

## Новая проекция

Read-модель без окна неполных данных строит новая проекция под новым `name:` со своими таблицами;
кода для этого в библиотеке нет (ADR-0011). Переход на неё SHOULD идти в три выкладки:

1. Новый модуль (`version: 1`) и миграция его таблиц, read-путь прежний; ждать `info` «цель
   пересборки достигнута» с новым `projection=`.
2. ReadRepo читает новые таблицы, модуль старой проекции удалён.
3. Миграция удаляет таблицы старой проекции и её строку чекпоинта («Удаление»).

- Таблицы проекции MUST NOT удаляться в выкладке, которая убирает её модуль или читающий их
  ReadRepo: миграция идёт до смены кода, и старые ноды ещё проецируют и читают.
- Выкладки 2 и 3 MAY совмещаться, если миграции потребителя идут после смены кода на всех нодах.

```text
# плохо — таблицу account_list удаляет миграция выкладки, которая убирает её проекцию и ReadRepo
выкладка 1: AccountList.ProjectionV2, create table(:account_list_v2)
выкладка 2: ReadRepo → account_list_v2, AccountList.Projection удалён, drop table(:account_list)

# хорошо
выкладка 1: AccountList.ProjectionV2, create table(:account_list_v2); ждать info о цели
выкладка 2: ReadRepo → account_list_v2, AccountList.Projection удалён
выкладка 3: drop table(:account_list), delete_checkpoint("account_list")
```

## Удаление

Проекция, убранная из кода, просто не запускается, а её строку `es_checkpoints` библиотека сама
не удаляет: при поэтапной выкладке проекция ещё жива на старых нодах.

- Строку удалённой проекции MUST удалять миграция потребителя, которая удаляет её таблицы, —
  `Core.Es.Migration.delete_checkpoint/1`.
- Имя удалённой проекции MUST NOT переиспользоваться: забытая строка вернула бы новую проекцию на
  чужой чекпоинт, без `clear/0` и с середины истории.

```elixir
# плохо — новая проекция под именем удалённой: её version: 1 застанет чужую строку чекпоинта
use Core.Es.Projection,
  name: "account_list",
  events: [Account.Event.Opened, Account.Event.Renamed]

# хорошо — миграция выкладки 3: таблицы и строка чекпоинта удалённой проекции
def up do
  drop table(:account_list)
  Core.Es.Migration.delete_checkpoint("account_list")
end

def down, do: raise(Ecto.MigrationError, "удаление проекции account_list необратимо")
```

## Эксплуатация

Метрики проекций отдаёт `Core.Es.PromEx`: перечень и подключение — README. Алерты
проекций приложение SHOULD заводить по таблице; пороги — `<порог>` и `for:` — выбирает само, по
объёму истории и нагрузке. Имена метрик — с префиксом PromEx `project_prom_ex_es_`.

| Алерт | PromQL | Смысл |
|---|---|---|
| `EsProjectionRetrying` | `sum by (projection, error) (increase(project_prom_ex_es_projection_retry_total[5m])) > 0`, `for: <порог>` | пачка отказывает подряд и чекпоинт стоит; событие отказа — `event_id=` в `warning` читателя |
| `EsProjectionLagging` | `max by (projection) (project_prom_ex_es_projection_lag_seconds) > <порог> and on (projection) max by (projection) (project_prom_ex_es_projection_rebuilding) == 0` | проекция не успевает за записью: read-модель отстаёт, `await` уходит в `:projection_timeout` |
| `EsProjectionRebuildLong` | `max by (projection) (project_prom_ex_es_projection_rebuilding) == 1`, `for: <порог>` | пересборка идёт дольше ожидаемого; прогресс — убывание `project_prom_ex_es_projection_lag_seconds` |
| `EsProjectionOutdated` | `max by (projection) (project_prom_ex_es_projection_outdated) == 1`, `for: <порог>` | код проекции на ноде старше строки чекпоинта дольше выкладки: выкладка застряла или `version:` понижена |
| `EsProjectionSignalLost` | `increase(project_prom_ex_es_projection_signal_received_total[10m]) == 0 and on (repo) sum by (repo) (increase(project_prom_ex_es_projection_signal_sent_total[10m])) > 0`, `for: <порог>` | кластер шлёт сигнал чекпоинта, а нода его не получает: соединение слушателя потеряно или стоит за pgbouncer в transaction mode, `await` на ноде идёт шагами |

- `EsProjectionLagging` MUST идти с условием `rebuilding == 0`: при пересборке отставание равно
  возрасту непройденной истории, и алерт горел бы на каждой пересборке — её ведёт
  `EsProjectionRebuildLong`.
- Отставание одинаково на всех нодах: агрегировать его SHOULD через `max by (projection)`, а не
  `sum` — сумма умножила бы значение на число нод.
- `EsProjectionSignalLost` MUST держать серию ноды слева от `and` и условие `== 0`, а не долю
  потерь (ADR-0028). Нода с `notifications: false` серий не отдаёт, и алерт на ней не горит.
- Алерт SHOULD NOT заводиться на падение читателей и процессов агрегата — его ведёт
  `WorkerDown` (`21-observability.md`, «Рекомендованные алерты»); на `checkpoint_orphan` —
  сирота штатна между выкладками 2 и 3 новой проекции; на отказ записи снапшота,
  `version_mismatch` процесса агрегата и `await` с `:timeout`.

```yaml
# плохо — отставание без условия пересборки: алерт горит на каждой пересборке
- alert: EsProjectionLagging
  expr: max by (projection) (project_prom_ex_es_projection_lag_seconds) > 300

# хорошо
- alert: EsProjectionLagging
  expr: >
    max by (projection) (project_prom_ex_es_projection_lag_seconds) > 300
    and on (projection) max by (projection) (project_prom_ex_es_projection_rebuilding) == 0
  for: 5m
```

Тест `EsProjectionSignalLost` на `promtool test rules` (правило в `alerts.yml` — с `for: 5m`): нода
`b` не получает, пока кластер шлёт, — алерт; нода `a` получает — тишина.

```yaml
rule_files: [alerts.yml]
tests:
  - interval: 1m
    input_series:
      - series: 'project_prom_ex_es_projection_signal_sent_total{instance="a", repo="Project.Infra.DAO"}'
        values: '0+5x30'
      - series: 'project_prom_ex_es_projection_signal_received_total{instance="a", repo="Project.Infra.DAO"}'
        values: '0+5x30'
      - series: 'project_prom_ex_es_projection_signal_sent_total{instance="b", repo="Project.Infra.DAO"}'
        values: '0x30'
      - series: 'project_prom_ex_es_projection_signal_received_total{instance="b", repo="Project.Infra.DAO"}'
        values: '0x30'
    alert_rule_test:
      - eval_time: 20m
        alertname: EsProjectionSignalLost
        exp_alerts:
          - exp_labels: {instance: b, repo: Project.Infra.DAO}
```

## Связанные правила

- События, кодек и совместимость тегов — `14-events-outbox.md`
- Дерево процессов и `watch_list` — `17-otp-concurrency.md`
- Дерево проекций в приложении — `deps/core/docs/rules/app/17-otp-concurrency.md`
- ReadRepo и View — `13-repos.md`
- Раскладка проекций и read-модели — `deps/core/docs/rules/app/13-repos.md`
- Кеш read-модели — `deps/core/docs/rules/app/16-caching.md`
- Тесты проекций — `19-testing.md`
- Span пачки проекции — `21-observability.md`
- Персональные данные и событие уничтожения ключа — `23-personal-data.md`
