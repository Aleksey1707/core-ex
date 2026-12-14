# Ошибки приложения

- **Область.** Каталоги `<Owner>.Errors` (`lib/project/**/errors.ex`,
  `lib/project_ingest/errors.ex`), словарь `ns` приложения, секреты, обработка ошибок на границах
  HTTP, MQ и фоновых прогонов.
- **Читать перед.** Введением нового кода ошибки или каталога, работой с секретами, правкой
  обработчика на границе.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Структуру `%Error{}`, конструкторы `Error.domain/1,2` и `Error.app/1,2`, cause-цепочки, матрицу
категорий (доменное / прикладное / ошибка программиста) и механику `sensitive:` нормирует
`deps/core/docs/rules/12-errors.md`. Здесь — как это раскладывается в приложении.

## Словарь `ns`

`ns` — предметная **категория** ошибки, а не модуль-источник и не ключ пространства разрешений
(`ns:` декларации доступа).

- Каждый агрегат держит свой `ns` и свой каталог. Каталог, чьи ошибки возвращает не агрегат, лежит
  у модуля, чьи функции его возвращают: `<Owner>.Errors` рядом с владельцем (значение, read-модель
  без таблицы), в подсистеме — `Project.<Subsystem>.Errors`, во входе внешней системы — ошибки
  разбора её формата `ProjectIngest.Errors` (`10-architecture.md`, «Boundary»). Отказ доступа —
  контракт
  порта, и его каталог `Project.Authz.Errors` лежит в порте: его возвращают все реализации
  (`10-architecture.md`, «Проверка доступа»). Каталог с несколькими владельцами (значения и usecases
  нескольких агрегатов контекста) лежит в `errors.ex` контекста — `Project.Domain.<BC>.Errors` в
  `lib/project/domain/<bc>/errors.ex`; другие контексты и подсистема ссылаются на него через
  `exports` контекста (`10-architecture.md`, «Boundary»).
- Новый `ns` MUST появляться вместе с каталогом: `ns` без каталога — это `Error.domain/1`
  россыпью по коду, которую нельзя ни перечислить, ни проверить.
- Два каталога с одним `ns` — дефект: по ошибке становится не видно, из какой области она
  пришла.
- `ns` доменной ошибки уходит клиенту в `code` обёртки ответа — `"<ns>/<code>"`
  (`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»; ADR-0067). После первого релиза
  приложения `ns` каталога, как и его коды, MUST NOT меняться: переименование ломает клиента,
  который ветвится по коду (`00-index.md`, «Первый релиз»).
- `ns`, которые ставит библиотека (`deps/core/docs/rules/12-errors.md`, «Источники `%Error{}`
  в проекте»), приложению не принадлежат: `ns` своего каталога MUST NOT совпадать с ними, а
  дублировать коды библиотеки в каталогах как свои MUST NOT. Обязательные коды репозиториев
  (`:not_found`, `:version_mismatch`, …) — не дубль: их каталог несёт по контракту `errors:`
  (`deps/core/docs/rules/12-errors.md`, «Каталог агрегата (`<Aggregate>.Errors`)»).
- Прикладная ошибка инфраструктурного адаптера (объектное хранилище, внешний сервис) MAY жить
  без каталога: у неё один источник и `kind: :app`.

```elixir
# плохо — после первого релиза: клиент ветвился по "account/not_found", а получит
# "client_account/not_found"
def ns, do: :client_account

# хорошо — каталог переехал или переименован, ns прежний
def ns, do: :account
```

Полный словарь `ns` — таблица в локальном своде приложения: это инвентарь, а не норма.

## Каталоги агрегатов

Каталог — `Project.Domain.<BC>.<Aggregate>.Errors` у агрегата, `<Owner>.Errors` — у владельца без
агрегата (`12-errors.md`, «Словарь `ns`»). Отдельной нормы пути у него нет: путь следует из имени
(`10-architecture.md`, «Раскладка») — `lib/project/domain/<bc>/<aggregate>/errors.ex`, в каталоге
агрегата. Какие коды в нём проверяет сборка репозитория и почему catch-all MUST NOT —
`deps/core/docs/rules/12-errors.md`, «Каталог агрегата (`<Aggregate>.Errors`)».

Каталог с доменными кодами MUST объявлять `domain/3` и `domain/4`. `domain/4` — default head
`def domain(module, code, detail, message \\ nil)`, а не отдельная клоза `domain/3`, которая
делегирует в `domain/4`: арности раскрывает заголовок, клозы идут по коду.

```elixir
@ns :orders

@doc "Доменная ошибка каталога; `message` заменяет текст по умолчанию."
@spec domain(module(), atom(), term()) :: Error.t()
@spec domain(module(), atom(), term(), String.t() | nil) :: Error.t()

def domain(module, code, detail, message \\ nil)

def domain(module, :not_found = code, detail, message),
  do: domain_error(module, code, detail, message || "Запись не найдена")

@doc "Прикладная ошибка с модулем-источником."
@spec app(module(), atom(), term()) :: Error.t()

def app(module, :cycle_failed = code, detail),
  do: app_error(module, code, detail, "Цикл не разорван")

@doc "Прикладная ошибка без модуля-источника."
@spec app(atom(), term()) :: Error.t()

def app(:no_route = code, detail),
  do: app_error(code, detail, "Маршрут не найден")

# ---

defp domain_error(module, code, detail, message),
  do: Error.domain(module, code: code, ns: @ns, message: message, detail: detail)

defp app_error(module, code, detail, message),
  do: Error.app(module, code: code, ns: @ns, message: message, detail: detail)

defp app_error(code, detail, message),
  do: Error.app(code: code, ns: @ns, message: message, detail: detail)
```

- каждая клоза `domain` принимает `message` и подставляет текст по умолчанию через
  `message || "текст"`: `nil` включает текст клозы, а `""` его не заменяет и отклоняется
  `Error.domain` как ошибка программиста;
- `domain/4` заменяет только `message`; `code`, `ns` и `detail` прежние. Текст по умолчанию
  стабилен после первого релиза (`00-index.md`, «Первый релиз»): уточнение контекста передаётся
  `domain/4` на call site, а не правкой клозы;
- клозы объявляются pattern-matching по коду, без catch-all: пропущенный код даёт
  `FunctionClauseError`, и проверка сборки находит его как раньше; `detail` принимает `nil`;
- `@type code` MUST NOT: в `@spec` код — `atom()`, перечень кодов задают клозы;
- один `@doc` и один `@spec` на арность; per-code `@doc` и `@spec` MUST NOT: описание относится
  ко всей функции, а не к одному коду;
- `@ns` — атрибут модуля; `ns/0` возвращает его;
- `Error.domain` и `Error.app` вызывает только приватный helper после `# ---`: `domain_error/4`
  передаёт `code`, `ns: @ns`, `message` и `detail`; `app_error/4` — с модулем-источником,
  `app_error/3` — без. Helper заводится под коды, которые каталог объявляет;
- прикладные ошибки: `app/3` — есть модуль-источник, `app/2` — нет; текст задаёт клоза,
  `app/4` MUST NOT;
- `module` приходит аргументом (`__MODULE__` вызывающего);
- сборка зовёт `domain/3`: default head передаёт `nil`, и клоза берёт текст по умолчанию;
- возврат — `%Error{}`; обёртку `{:error, _}` оставляет вызывающий;
- repo-коды живут в том же каталоге и подключаются `use Repo.Pg, errors: <Aggregate>.Errors`
  через родителя агрегата, не через leaf-алиас `Errors` (`deps/core/docs/rules/20-agreements.md`,
  «Алиасы модулей»);
- у event-sourced агрегата в каталоге — `:version_mismatch`, `code:` модулей ключа
  `key_reservations:` и коды, которые возвращает `decide` (`:not_found`, `:already_exists`, …);
  clause `:unknown_event_type` и `:reservation_unresolved` MUST NOT — эти ошибки строит
  библиотека сама (`ns: :es`; вторая — прикладная, `kind: :app`);
- каталог MUST NOT зависеть от usecases и репозиториев: его читают и домен, и persist.

## Чувствительные данные

- Механика `sensitive:` / `personal:`, структуры, колонки и чек-лист нового секрета —
  `deps/core/docs/rules/12-errors.md`, «Чувствительные данные»; разметка ПДн и ПДн-места —
  `deps/core/docs/rules/23-personal-data.md`, «Разметка» и «ПДн-место».
- Ключи шифрования приходят конфигурацией и в домен не попадают.
- Значение, которое секретом не является, но наружу не отдаётся (ключ объекта в хранилище,
  внутренний идентификатор), обрывается **на презентере** и MUST быть закрыто его тестом:
  read-модель его несёт, ответ — нет (`15-web-api.md`).

## Границы

- HTTP: `FallbackController` таблицы статусов не содержит — он зовёт маппер и отправляет ответ
  (`15-web-api.md`, «FallbackController»). Таблица кодов `Core.Web.ErrorMapper`, константный
  текст 401 и расширение своими клозами `map/1` — `deps/core/docs/rules/10-architecture.md`,
  «Граница HTTP».
- Отказ доступа, который `ErrorMapper` понимает сам, — доменная ошибка с кодом `:access_denied`
  (403) или `:unauthorized` (401, учётной записи нет или она заблокирована); иной код отказа — своя
  клоза `map/1`.
- Что клиент и лог получают по категории ошибки — `deps/core/docs/rules/12-errors.md`, «Матрица
  категорий».
- Незамапленный constraint (`write_failed`, `deps/core/docs/rules/12-errors.md`, «Источники
  `%Error{}` в проекте») даёт 500 вместо внятного ответа и лечится декларацией
  `constraint_errors` (`13-repos.md`), а не клозой `map/1`.
- MQ и фоновые задачи: `{:error, _}` — только прикладные и транспортные сбои, которые чинит
  повтор; доменная ошибка обработки — явный `{:skip, reason}` с логом или `{:reject, error}` в
  DLQ (`14-events-outbox.md`, «Подписчики»).
- Фоновый прогон логирует `Error.format_chain/1`: оператору нужна цепочка причин, а не только
  внешний текст (`21-observability.md`).

## Ошибка строки в пакетной обработке

Прогон, который читает пачку строк из внешнего источника, MUST переживать испорченную строку:

- маппер строки отдаёт **доменную** ошибку своего каталога;
- вызывающий превращает её в счётчик пропусков и запись `debug`, а прогон продолжается;
- инфраструктурный сбой (нет соединения, отказ записи) — не строка, а прогон: он поднимается
  наверх и завершает прогон отказом;
- строка, отвергнутая самой базой, пропускается тем же способом, но запись MUST идти в
  `Core.DAO.Savepoint.run/2` — без savepoint нарушенный constraint оставляет транзакцию
  пачки в состоянии aborted, и пропуск одной строки оборачивается провалом всего commit.
  Обработку строки MAY нести аннотация `@savepoint` (`deps/core/docs/rules/13-repos.md`,
  «Аннотация `@savepoint` (`Core.DAO.Savepoint`)»): откат шага так же не роняет транзакцию
  пачки.

Пропуски MUST быть видимы и MUST нести причину: счётчик уходит в итог прогона и в метрику с
разбивкой по коду ошибки (`21-observability.md`). Одно число на всю выгрузку не говорит,
чинить ли маппер, справочник или ждать правки источника, а построчный `debug` в проде выключен.

## Связанные правила

- Доменные примитивы и агрегаты — `11-domain.md`
- Коды репозиториев и `constraint_errors` — `13-repos.md`
- Ошибки на границе HTTP — `15-web-api.md`
- Идемпотентность и DLQ — `14-events-outbox.md`
- Уровни логирования — `20-agreements.md`
- Тест «секрет не утекает» — `19-testing.md`
