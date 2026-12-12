# Фикстура-потребитель

Приложение на `Core`, которое видит библиотеку зависимостью (`{:core, path: "../.."}`), — так же, как
её видит настоящий потребитель. Проверяет четыре вещи, все — шагом `make consumer-check`:

- **раскладку**: `lib/` — живой образец bounded context по своду потребителя
  (`docs/rules/app/10-architecture.md`, «Раскладка»), и `boundary_lint --consumer` и `spec_lint`
  проходят на нём без нарушений; линтеры печатают все нарушения, и шаг на них падает, не доходя до
  сверки;
- **границы**: контекст, кодек и сток — границы Boundary с именами из таблицы namespaces
  (`docs/rules/app/10-architecture.md`, «Top-level namespaces», «Boundary»); ссылка чужой границы на
  неэкспортированный модуль контекста и ссылка web на `DAO`, в том числе значением, — предупреждения
  сборки; корня приложения у фикстуры нет: дерева процессов она не поднимает, и объявлений
  контекста `Supervision` склеивать некому;
- **вывод типов** (ADR-0014): предупреждения компилятора и Boundary фикстуры сверяются с маркерами в
  её исходниках; шаг падает, если ожидаемое предупреждение пропало или появилось лишнее;
- **шов кеша без клиента**: в `deps` фикстуры нет `cachex`, поэтому
  `Core.Cache.ReadRepo.Cache.get/2` отдаёт `{:error, :unavailable}`, а не падает.

Зачем отдельный проект: внутри самой библиотеки её модули для компилятора — «тот же проект», и
сигнатуры `Core.*` в выводе не участвуют. Картину потребителя даёт только зависимость.

## Состав

- `lib/` — корректный потребитель, разложенный по правилу «путь файла = имя модуля»:

  ```text
  lib/consumer/infra.ex, infra/{dao,stream_id}.ex    # граница-сток: DAO и namespace UUIDv5
  lib/consumer/codec.ex, codec/{internal,external}.ex  # граница кодека: реестр плагинов из `codec_plugins/0` контекста, Prim-профили, фасады
  lib/consumer/domain/sales.ex                       # оглавление — корень границы контекста
  lib/consumer/domain/sales/<aggregate>{.ex,/**}     # каталог агрегата: cmd/, event/, репозитории, кодеки
  lib/consumer/domain/sales/<aggregate>/client/usecases.ex  # usecases актора Client
  lib/consumer/domain/sales/values/<value>.ex        # значения без владельца: UserID, DeliveryID, …
  lib/consumer/domain/sales/activity/                # read-модель по назначению со своей проекцией
  lib/consumer_web/presenters/event.ex               # граница web: событие страницы событий со сведениями
  lib/consumer_web/schemas/event.ex                  # граница web: событие страницы событий на wire
  ```

  Контекст `Consumer.Domain.Sales` — граница верхнего уровня: `deps` — кодек и сток, `exports` — модули
  usecases, типы ID, семейства событий, модули outbox и плагины кодека; оглавление объявляет
  `codec_plugins/0`, а `Consumer.Codec.plugins/0` склеивает их и добавляет `Core.Outbox.Codec`. Агрегаты `Account` (состояние и
  команда `Account.Cmd.Rename` — структуры по полям `use Core.Struct`, кодек с
  `upcasts:`, модули ключа `Account.NameKey` и ключа из ПДн `Account.HolderKey` с `personal: true` в
  `key_reservations:` у репозитория счёта, процесс), `Order` (enum `Order.Status` отдельным файлом в
  guard `is_enum/2` самого агрегата), `Ping` (кодек только из событий без нагрузки), `Grants` (два события делят нагрузку-Prim, третье несёт `Es.ValueChanged`,
  четвёртое — нагрузку по полям с вариантами семейств `union:`, пятое — нагрузку по полям с множеством
  `set:` и словарём `map:`; клаузы нагрузки кодек выводит сам; состояние и команда `Grants.Cmd.Assign` —
  структуры по полям с `set:` и `map:`),
  `Itinerary` (синтетический сценарий Core: шаги маршрута — открытые `channel` / `status` /
  `attempts` рядом с вложенными ПДн-местами `recipient` / `content`; типы чтения и записи шага,
  проекция с явной обработкой `%Destroyed{}`),
  `NeverFails` и `AlwaysFails` (`decide` никогда не ошибается / только ошибается), события `Parcel` без
  агрегата (кодек вне фасада, владелец потока — struct `Parcel`), идентификаторы из ключа (`DeliveryID`, составной ключ —
  `InspectionID`), read-модель `Activity` с проекцией на события двух агрегатов и событие уничтожения ключа, dump-only плагин
  фасада `Account.Card.Codec`, плагин по полям `Account.Profile.Codec` (с полями `union:`, `set:` и `map:`), нагрузка по полям
  `Account.Event.Renamed.Payload`, ручной плагин нагрузки `Account.Event.Opened.Payload` (`Account.Codec`) и представление `Account.View` с `jsonb:` по типу `Account.Profile` и
  семейству `Account.Profile.Channel` (спеку пере-дампа выводят их плагины). Подписи событий
  (`Core.Labels.*`): название у `Account.Event.Renamed`, `Account.Event.Opened` и `Account.Event.Closed`,
  подписи полей нагрузки `Renamed`, спека видимых полей `fields:` у ручной нагрузки `Opened` и у вариантов
  семейства `Account.Profile.Channel`, название и подпись изменения `change:` у `Grants.Event.Replaced`
  (`Es.ValueChanged`), подписи значений `Order.Status` и вызов его `label/1` в usecases заказа, вид id
  каждого вида — ссылка на запись `Account.ID` и учётная запись `Values.UserID` с резолвером
  `Account.Query` (`Core.Labels.Resolver`), только id `Grants.RoleID`, — Prim текстом `Account.Currency` и
  словарь ссылок страницы потока счёта (`Core.Labels.Refs.get/2`) в его usecases; событие страницы событий —
  `ConsumerWeb.Schemas.Event` с `use Core.Web.Event` и ссылкой на учётную запись `user_ref:`, с точечной
  правкой результата `to_wire/2`, и `ConsumerWeb.Presenters.Event` с теми же опциями и `labels: true` —
  с названием и сведениями; оба на внешнем профиле кодека, без `open_api_spex`.
  Актор `Client` — usecases с типовыми вызовами в каталоге каждого агрегата и read-модели; создание счёта ждёт проекцию `Activity` по `wait:`.
  Собирается без единого предупреждения — это страховка от ложных срабатываний. «Корректный» здесь —
  по типам и раскладке: `@doc` и `@spec` не пишутся, на вывод типов они не влияют, а Credo и прочие
  линтеры библиотеки фикстуру не проверяют.
  Образец — раскладка, а не содержимое модулей: тела usecases — типовые вызовы для храповика (голое
  состояние без `%Context{}`, `Core.Es.Transact.run` вокруг команды event-sourced агрегата либо процесс
  агрегата), read-модель
  `Activity` — одна проекция без таблиц, View и ReadRepo, `NeverFails` и `AlwaysFails` живут на
  командах и событиях `Order`. Тело usecase и состав read-модели берутся из свода, а не отсюда.
- `scenarios/` — сценарии: функция или модуль на одну ошибку, над ошибочной строкой маркер. Сценарии
  `ConsumerTest.*` — граница без проверок (`scenarios/consumer_test.ex`), как test support
  приложения: их ошибки — вывод типов, а не границы; сценарий границы — своя граница верхнего уровня
  (`Consumer.Foreign` — подсистема, `ConsumerWeb` — web с `check: [aliases: true]`).
  Коды сценариев (A3, E4b, …) — из `.scratch/es-type-safety/research/02-core-es-blind-spots.md`;
  буква после номера — вариант сценария карты (`B1p` — B1 с нагрузкой другого агрегата литералом).
  Каталог лежит вне `lib/` (`elixirc_paths` в `mix.exs`): сценарии — намеренно ошибочный код и
  образцом раскладки не служат, линтер их не проверяет.
- `check.exs` — сверка и runtime-проверка шва кеша без `cachex`, `selftest.sh` — самопроверка сверки.

Версии зависимостей берутся из `mix.lock` библиотеки (`lockfile:`), сборка — в своём `_build`
(окружение `dev`): `_build` и lock библиотеки шаг не трогает. `boundary` — зависимость только фикстуры,
но её версия — строка того же lock.

## Запуск

```bash
make consumer-check                                   # из корня библиотеки

cd fixtures/consumer
mix deps.get                                          # первый раз; без сети — HEX_OFFLINE=1 из кеша hex
elixir ../../scripts/boundary_lint.exs --consumer     # раскладка lib/
elixir ../../scripts/spec_lint.exs                    # форма результата в типах
mix run --no-start --no-compile check.exs             # сверка
mix run --no-start --no-compile check.exs --dump      # все предупреждения: file:line: заголовок [функция]
bash selftest.sh                                      # самопроверка сверки
```

Сверка пересобирает изменённый core сама. Dialyzer на фикстуре не запускается.

Новый модуль корректной части ложится в `lib/` по своду потребителя: по пути своего имени, всё об
агрегате — в его каталоге, вызов — в модуле usecases актора; оглавление `sales.ex` дополняется картой, а
модуль, нужный чужой границе, — его `exports`. Модуль вне границ Boundary репортит предупреждением.

`selftest.sh` проверяет четыре исхода и откатывает свои правки: исходное состояние — `ok`; маркер над
строкой без предупреждения — провал; предупреждение без маркера — провал; сдвиг строк на семь — `ok`.

## Маркер

```elixir
# A3 — состояние другого агрегата
def a3_foreign_state(%Order{} = state, %Account.Cmd.Open{} = command),
  # expect: incompatible types given to Consumer.Domain.Sales.Account.execute/2
  do: Account.execute(state, command)
```

- Маркер — отдельная строка `# expect: <начало заголовка>` над строкой, на которую указывает
  предупреждение; комментарии и пустые строки между ними допустимы, несколько маркеров подряд
  относятся к одной строке.
- Сверяется начало первой строки сообщения, а не текст целиком: сообщения компилятора — не контракт.
- Строку предупреждения показывает `--dump`: у многострочного вызова это строка самого вызова или
  clause, а не строка `def`.

## Как добавить сценарий

1. Одна ошибка — одна функция или модуль в `scenarios/`, комментарий с кодом сценария.
2. `mix run --no-start --no-compile check.exs` — новое предупреждение придёт как «лишнее» с файлом,
   строкой и заголовком.
3. Поставить маркер над этой строкой и прогнать сверку ещё раз.

Сценарий, который компилятор пропускает, в фикстуру не добавляется: храповик держит только ожидаемые
предупреждения. Правка библиотеки, которая делает такую ошибку видимой, добавляет сценарий вместе с
маркером. При подъёме версии Elixir `make consumer-check` — первый шаг, который надо прогнать.
