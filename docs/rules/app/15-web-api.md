# Web API

- **Область.** `lib/project_web/**`: контроллеры, схемы OpenApiSpex, презентеры, плаги,
  `FallbackController`, роутер и эндпоинт.
- **Читать перед.** Новым ресурсом или экшеном, правкой схемы запроса и ответа, презентера,
  плага аутентификации и обработки ошибок HTTP.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Общую часть границы даёт библиотека: обёртка ответа и её схема (`Core.Web.Response`,
`Core.Web.Response.Schema`), разбор параметров (`Core.Web.Params`), таблица `%Error{}` → статус
(`Core.Web.ErrorMapper`), camelCase (`Core.Web.Keys`), сервер метрик (`Core.Web.MetricsPlug`),
проверки живости и готовности (`Core.Web.HealthPlug`), событие страницы событий на wire с названием
и сведениями (`Core.Web.Event`) —
`deps/core/docs/rules/10-architecture.md`, «Граница HTTP». Приложение её конфигурирует, а не
повторяет: своих копий этих модулей быть не должно.

## Поверхности и версии

- Поверхность (публичная, системная, callback внешней системы) — свой префикс и свой пайплайн
  плагов.
- Версия API — каталог `v1` со своим `ApiSpec` (`ProjectWeb.<Api>.<Version>.ApiSpec`): `servers` и
  `info.version` одни на документ, поэтому спецификация — на версию. Спецификация —
  `<префикс версии>/openapi`, UI — `<префикс версии>/swaggerui`. Следующая версия заводится
  соседним каталогом со своим `ApiSpec`, а не флагом внутри существующих модулей. До первого
  релиза приложения несовместимая правка идёт в текущей версии на месте (`00-index.md`, «Первый
  релиз»).
- Выборка с фильтрами — `POST /<resource>/search`, чтение по идентификатору — `GET`, действие над
  агрегатом — `POST /<resource>/:id/<action>`.
- Тело выборки несёт фильтр, страница (`limit` / `offset`) MUST идти в query — и у
  `POST /<resource>/search`, и у `GET`-коллекции. Страница — не условие выборки, а способ её
  листать: фильтр задаёт набор записей, страница — окно в нём, и следующая страница — тот же запрос
  с другим query. Разбор и описание в `operation/2` — «Controller».

  Проверяется: `use Core.Web.ApiSpecCase` (`19-testing.md`, «Ратчеты») — свойства `limit` /
  `offset` в схеме тела запроса.
- Литеральный сегмент MUST объявляться раньше параметра (`/spec` до `/:id`): маршрутизатор
  берёт первый совпавший маршрут.

## Раскладка

Путь файла следует из имени модуля (`10-architecture.md`, «Раскладка»). Корень `ProjectWeb` MUST
состоять из поверхностей и модулей таблицы: модуль без роли в корне (`Helper`, `Parse`) не
находится по имени, и под него заводят второй такой же.

| Модуль | Что держит |
|---|---|
| `ProjectWeb.<Api>` | поверхность: namespace её версий и ресурсов |
| `ProjectWeb.<Api>.<Version>.ApiSpec` | спецификация версии поверхности и её схема аутентификации |
| `ProjectWeb.<Api>.<Version>.<Resource>.Controller` | контроллер ресурса |
| `ProjectWeb.<Api>.<Version>.<Resource>.Schemas.*` | схемы этого ресурса |
| `ProjectWeb.<Api>.<Version>.<Resource>.Params.*` | разбор входа ресурса: query и body → Prim, фильтр, attrs |
| `ProjectWeb.<Api>.<Version>.<Resource>.<Nested>.*` | вложенный ресурс (`/orders/:id/items`) |
| `ProjectWeb.<Api>.<Version>.<Group>.<Resource>.*` | ресурс группы без своего ресурса (`/security/roles`): `<Group>` — только namespace, его `Schemas` и `Params` — по той же лестнице |
| `ProjectWeb.<Api>.<Version>.Schemas.*` | схемы, общие для ресурсов одной версии поверхности |
| `ProjectWeb.<Api>.Schemas.*` | схемы, общие для версий одной поверхности |
| `ProjectWeb.Schemas.*` | схемы, общие для поверхностей: ответ записи `Written` / `Created`, заголовки `Prefer` / `Preference-Applied` |
| `ProjectWeb.Params.*` | разбор входа, общий для поверхностей; общий для версий или ресурсов — `<Api>.Params.*`, `<Api>.<Version>.Params.*` |
| `ProjectWeb.Presenters.*`, `ProjectWeb.Plugs.*` | View / domain → map ответа, одна форма на весь HTTP-слой; контекст и аутентификация. Презентер или плаг одной поверхности (версии, ресурса) — по той же лестнице, что `Schemas` |
| `ProjectWeb.FallbackController`, `ProjectWeb.ErrorMapper` | ответ на ошибку и таблица статусов; один на приложение в корне, MAY — свой у поверхности (`<Api>.FallbackController`) |
| `ProjectWeb.ErrorJSON` | ответ Phoenix на исключение (`render_errors:` у `Endpoint`) |
| `ProjectWeb.Accepted` | режим ожидания `wait:` из `Prefer` и ответ команды по результату usecase — 200, 202 или 204, ответ удаления; один на приложение («Ожидание проекции») |
| `ProjectWeb.Endpoint`, `ProjectWeb.Router`, `ProjectWeb.Telemetry` | обвязка Phoenix |

```text
lib/project_web/<api>/<version>/api_spec.ex
lib/project_web/<api>/<version>/<resource>/controller.ex
lib/project_web/<api>/<version>/<resource>/schemas/*.ex
lib/project_web/<api>/<version>/<resource>/params/*.ex
lib/project_web/<api>/<version>/<resource>/<nested>/controller.ex
lib/project_web/<api>/<version>/schemas/*.ex
lib/project_web/<api>/schemas/*.ex
lib/project_web/{schemas,params}/*.ex
lib/project_web/{presenters,plugs}/*.ex
lib/project_web/{error_mapper,fallback_controller,error_json,accepted}.ex
lib/project_web/{endpoint,router,telemetry}.ex
```

- Поверхность MUST быть своим namespace `ProjectWeb.<Api>`: префикс, пайплайн и спецификации у
  поверхностей разные («Поверхности и версии»).
- Общее для нескольких поверхностей — `FallbackController`, `ErrorMapper`, `Presenters`, `Plugs`,
  `Schemas` — MUST лежать в корне `ProjectWeb`, а не в одной из поверхностей: иначе вторая
  поверхность ссылается на первую.
- Ресурс — каталог: контроллер и его схемы лежат рядом, а не по типам файлов. Вложенный ресурс
  MUST быть вложенным namespace родителя, а не соседним ресурсом.
- Схема, которую делят два ресурса, две версии или две поверхности, поднимается в `Schemas`
  ближайшего общего уровня (таблица выше), а не импортируется из соседнего ресурса. Разбор входа
  (`Params`), презентеры и плаги поднимаются по той же лестнице.
- Ответ записи — `ProjectWeb.Schemas.Written` (`id` и целое `version`, оба обязательны; 200 удаления
  и 202 любой команды) и `ProjectWeb.Schemas.Created` (`id`, обязателен; создание state-stored),
  обе — в `data` обёртки ответа, — MUST лежать в корне при любом числе поверхностей: форма ответа
  записи одна на приложение, и вторая поверхность берёт ту же схему, а не заводит копию. Туда же
  и по той же причине — определения заголовков ожидания `ProjectWeb.Schemas.Prefer`: параметр
  запроса `Prefer` и заголовок ответа `Preference-Applied` («Ожидание проекции»).
- Модуль одной поверхности лежит в её namespace, общий для поверхностей — в корне под ролью из
  таблицы. `Helper` и другие имена без роли — MUST NOT: новая роль корня — новая строка таблицы.
- `ErrorJSON` MUST лежать в `lib/project_web/error_json.ex`, а не в `controllers/`, куда его кладёт
  генератор Phoenix: путь — по имени модуля, `render_errors:` ссылается на модуль, а не на файл.

```elixir
# плохо — схема, общая для поверхностей, лежит в одной из них; вложенный ресурс — сосед родителя;
# ответ записи у единственной поверхности — в её namespace
defmodule ProjectWeb.Public.V1.Schemas.UserRef do
defmodule ProjectWeb.Public.V1.OrderItem.Controller do
defmodule ProjectWeb.Public.V1.Schemas.Written do

# хорошо — ответ записи в корне при любом числе поверхностей
defmodule ProjectWeb.Schemas.UserRef do
defmodule ProjectWeb.Public.V1.Order.Item.Controller do
defmodule ProjectWeb.Schemas.Written do

# плохо — модули без роли в корне web
defmodule ProjectWeb.Parse.OrderFilter do
defmodule ProjectWeb.Helper.Projection do

# хорошо — разбор входа у своего ресурса, ответ команды по `Prefer` — роль корня
defmodule ProjectWeb.Public.V1.Order.Params.Filter do
defmodule ProjectWeb.Accepted do
```

Поверхность — namespace `ProjectWeb.<Api>` хотя бы с одним `ProjectWeb.<Api>.<Version>.ApiSpec`, где
`<Version>` — `V<N>`. `ApiSpec` на уровне поверхности (`<Api>.ApiSpec`), в корне
(`ProjectWeb.ApiSpec`) или глубже (`Helper.Deep.ApiSpec`) поверхностью не делает. Отступление —
маркер
`web-root` и строка `DEBT.md` (`10-architecture.md`, «Отступление»).

Проверяется: `deps/core/scripts/boundary_lint.exs --consumer` — правило `web-root`: второй сегмент
`ProjectWeb.<X>` — модуль таблицы или поверхность. Нарушение — одно на namespace
`ProjectWeb.<X>`: на модуле `ProjectWeb.<X>.ApiSpec`, если он есть, иначе на первом модуле;
маркер ставится туда же.

## Аутентификация в плагах

Аутентификация живёт в плагах, а не в контроллерах.

- Плаг контекста MUST стоять первым: он кладёт `%Context{}` с shadow copy в `conn.assigns` и
  снимает ETS в `before_send` (`11-domain.md`). Плаг аутентификации только докладывает в него
  текущего пользователя — функцией фабрики `Project.ContextFactory.with_user/2`, а не записью
  аксессора: контекст собирает фабрика (`11-domain.md`, «Context»), и ключи его владельцев web
  не пишет.
- Отказ формируется на границе: плаг отвечает 401 сам и дальше `conn` не пускает.
- Тело 401 MUST собирать `Core.Web.ErrorMapper.unauthorized/1` с той же опцией
  `unauthorized_message:`, что у маппера приложения (удобнее — функцией самого маппера); свой
  литерал кода или текста — MUST NOT: код и текст константны независимо от причины (нет заголовка,
  битый токен, истёкшая сессия) и одни на всех путях отказа
  (`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»). Причина уходит в `Logger.debug`.
- Сеанс инициатора кладёт web-плаг приложения — функцией фабрики `with_session/2`, после плага
  аутентификации: без него события запроса уходят без сеанса (`11-domain.md`, «Context»).
- Существование и права пользователя плаг не проверяет — это работа usecase, иначе authz
  растечётся по двум слоям.
- Схема аутентификации MUST быть объявлена в `ApiSpec` своей версии поверхности, иначе UI не даёт
  подставить заголовок.

## Controller

- Бизнес-логика и authz в контроллере MUST NOT: только разбор параметров, вызов usecase и
  презентация.
- `%Context{}` берётся из `conn.assigns`.
- Сырые параметры и тело в usecase MUST NOT уходить: разбор в доменные значения — на границе
  входа (`10-architecture.md`, «Вход извне»). Параметры → доменные Prim через `Core.Web.Params`
  и `Result.and_then/2`; разбор тела в `attrs` — отдельным модулем, а не россыпью в экшене.
- Страница выборки — `Params.page(params, …)` из параметров экшена, фильтр — из
  `OpenApiSpex.body_params(conn)`. В `operation/2` страницу MUST описывать
  `parameters: Params.Schema.page/1` с теми же опциями, что у разбора: границы она берёт у
  `Core.Pagination.Limit` / `Core.Pagination.Offset`, а своё описание `limit` / `offset`
  разойдётся с ними молча.
- Optimistic lock: заголовок `If-Match` → `Version` через `Core.Web.Params`, форма разбора — по
  экшену:
  - команда MUST — `explicit_version/2` (`*` отвергается 400 `:current_not_allowed`), кроме
    случая ниже;
  - `*` на команде MAY — `expected_version/2`, если исход команды не зависит от состояния,
    которое видел клиент (выдача роли, увеличение счётчика);
  - команда без `If-Match` MUST NOT: забытый заголовок молча затирает конкурентные изменения,
    а `*` — видимое намерение;
  - чтение по версии SHOULD — `expected_version/2`: нет заголовка → 400 `:missing_param`,
    `*` → `:current`; `*` — видимое намерение читать текущее, как на команде, а клиент, который
    всегда шлёт `If-Match`, при гонке получает 412, а не молча чужую версию;
  - чтение по версии MAY — `optional_version/2`: нет заголовка → `:current`;
  - форма чтения выбирается проектом одна на все чтения по версии; другая форма в отдельном
    экшене MUST NOT — клиент API не угадывает, какому чтению нужен заголовок;
  - параметр `If-Match` в `operation/2` SHOULD описываться той же формой, что и разбор:
    `required` и тип — целое либо «целое | `*`».

  `If-Match` над незаведённым event-sourced агрегатом — ошибка домена, если команда отклонена,
  и отказ предусловия, если принята (`deps/core/docs/rules/13-repos.md`, «Write event-sourced
  агрегата»).
- Тело, где «ключ не передан» отличается от «передан `null`», разбирается функцией с явной
  семантикой (`{:ok, value} | :skip`), а не `Map.get/2`.
- Каждый экшен описывается `operation/2`; `@spec` у экшенов не требуется — контракт задаёт
  `operation/2` (`20-agreements.md`).
- Ответы: `Response.success/1` + `json/2`; ошибки — через `action_fallback`.
- Создание state-stored агрегата MUST отвечать `{id}` схемой `ProjectWeb.Schemas.Created`: usecase
  отдаёт только идентификатор (`10-architecture.md`, «Usecases»), проекции у агрегата нет. Создание
  event-sourced агрегата — «Ожидание проекции».

```elixir
# создание state-stored агрегата — `{id}`, в `operation/2` ответ `ProjectWeb.Schemas.Created`
def create(conn, _params) do
  body = OpenApiSpex.body_params(conn)

  with {:ok, name} <- body |> Params.get(:name) |> Result.and_then(&Agg.Name.new/1),
       {:ok, id} <- Agg.Client.Usecases.create(name, conn.assigns.context) do
    json(conn, Response.success(%{id: OutCodec.dump(id)}))
  end
end

# выборка — фильтр из тела, страница из query; в `operation/2`
# `parameters: Params.Schema.page(limit_default: 20)`
def search(conn, params) do
  with {:ok, filter} <- ProjectWeb.Public.V1.Order.Params.Filter.parse(OpenApiSpex.body_params(conn)),
       {:ok, {limit, offset}} <- Params.page(params, limit_default: 20),
       {:ok, page} <- Agg.Client.Usecases.search(filter, limit, offset, conn.assigns.context),
       do: json(conn, Response.success(Response.page_data(page, &ProjectWeb.Presenters.Order.to_map/1)))
end
```

```elixir
# плохо — забытый If-Match на команде становится :current и затирает конкурентную запись
with {:ok, version} <- Params.optional_version(params),
     {:ok, result} <- Agg.Client.Usecases.take(id, version, context, wait: ProjectWeb.Accepted.wait(conn)),
     do: ProjectWeb.Accepted.respond(conn, result, &render_taken/2)

# хорошо — команда требует явную версию
with {:ok, version} <- Params.explicit_version(params),
     {:ok, result} <- Agg.Client.Usecases.take(id, version, context, wait: ProjectWeb.Accepted.wait(conn)),
     do: ProjectWeb.Accepted.respond(conn, result, &render_taken/2)

# хорошо — чтение по версии: нет заголовка → 400, `*` → :current
with {:ok, version} <- Params.expected_version(params),
     {:ok, view} <- Agg.Client.Usecases.get(id, version, context),
     do: json(conn, Response.success(OutCodec.dump(view)))

# допустимо, если проект выбрал необязательный заголовок: нет заголовка → :current
with {:ok, version} <- Params.optional_version(params),
     {:ok, view} <- Agg.Client.Usecases.get(id, version, context),
     do: json(conn, Response.success(OutCodec.dump(view)))
```

## Ожидание проекции

Команда event-sourced агрегата отвечает представлением из read-модели, но его пишет проекция. Ждёт
её usecase — после commit, вне транзакции, по режиму `wait:`
(`deps/core/docs/rules/22-projections.md`, «Read-after-write»; `10-architecture.md`, «Usecases»).
Экшен выводит режим из заголовка `Prefer` (RFC 7240), передаёт его usecase и выбирает статус по
результату. Проекцию экшен не видит: она непубличная роль контекста.

Создание и upsert отвечают так же, как команда. Удаление ждёт проекцию так же, но MUST отвечать
не представлением, а `{id, version}` записи — одной схемой `ProjectWeb.Schemas.Written` на 200 и на
202: 200 значит, что read-модель удаление уже видит, 202 — что ещё нет. Почему не представление —
ADR-0055 (`deps/core/docs/adr/0055-create-and-upsert-respond-view.md`).

Готовность ждать задаёт клиент, а не операция: `Prefer` MUST понимать каждая команда
event-sourced агрегата, одинаково. Без ожидания ответ — всегда 202: 200 сохраняет смысл «`GET` уже
видит запись». Почему клиент и почему не 200 — ADR-0030
(`deps/core/docs/adr/0030-prefer-controls-projection-await.md`); почему ждёт usecase, а не экшен, —
ADR-0039 (`deps/core/docs/adr/0039-usecase-awaits-projection-by-wait.md`).

| `Prefer` | `wait:` usecase | Ответ | `Preference-Applied` |
|---|---|---|---|
| нет, неизвестное или неразборчивое предпочтение | предел хелпера (`await_timeout_ms:`) | `:projected` — 200, `:accepted` — 202 | нет |
| `respond-async`, `wait=0` | `:none` | 202 с `{id, version}` | `respond-async, wait=0` |
| `wait=N` | `min(N с, предел)` | `:projected` — 200, `:accepted` — 202 | `wait=<применённое>` |
| `respond-async, wait=N` | как `wait=N` | как `wait=N` | `wait=<применённое>`; на 202 — и `respond-async` |
| любое (пакетная команда с пустым пакетом) | любой | `:unchanged` — 204 без тела | нет |

`N` — секунды, MAY с дробной частью (`wait=0.2`): это шире RFC 7240. Точность и форму применённого
задаёт `Core.Web.Prefer`.
Почему дробь — ADR-0031 (`deps/core/docs/adr/0031-prefer-wait-accepts-decimal.md`).

Разбор заголовка и значение `Preference-Applied` по итоговому статусу — `Core.Web.Prefer`
(`parse/1`, `mode/2`, `applied/3`). Команда state-stored агрегата и чтение `Prefer` не разбирают и
`Preference-Applied` не ставят: ждать им нечего.

- Usecase команды, создания и upsert отдаёт `{:ok, {:projected, view}}` или
  `{:ok, {:accepted, id, version}}`, удаление — `{:ok, {:projected | :accepted, id, version}}`
  (`10-architecture.md`, «Usecases»):
  `:projected` — ответ 200, `:accepted` — 202 с `{id, version}`. `:projection_timeout` и
  `:projection_rebuilding` usecase уже перевёл в `:accepted`: запись применена, и до экшена ошибкой
  они не доходят.
  Пакетная команда с пустым пакетом отдаёт `{:ok, :unchanged}` — ответ 204 без тела и без
  `Preference-Applied`: записи не было, и ни 200 («`GET` уже видит запись»), ни 202 («ещё не
  видит») не верны (`deps/core/docs/adr/0051-batch-command-unchanged.md`).
- Операция такой команды MUST объявлять ответ `accepted:` со схемой `ProjectWeb.Schemas.Written`,
  операция удаления — её же и в `ok:`, пакетная команда — ещё и `no_content:` без схемы.
  Параметр-заголовок `Prefer` и заголовок ответа `Preference-Applied` на 200 и 202 операция MUST
  объявлять общими определениями `ProjectWeb.Schemas.Prefer` («Раскладка»): без них клиент об отказе
  от ожидания не узнает.
- Тело 200 и 202 — обёртка ответа `Response.success/1` (представление или `{id, version}` в `data`),
  204 — без тела (ADR-0062, `deps/core/docs/adr/0062-response-wrapper.md`).
- Ответ собирает один хелпер приложения — `ProjectWeb.Accepted` («Раскладка»): `wait/1` разбирает
  `Prefer` через `Core.Web.Prefer` и отдаёт режим `:none | pos_integer()` для `wait:` usecase,
  `respond/3` и `written/2` по результату usecase ставят `Preference-Applied` и отвечают 200 или
  202, `respond/3` на `:unchanged` — 204. Свой разбор `Prefer` в хелпере или экшене MUST NOT:
  разборы разойдутся.
- Экшен команды с read-моделью MUST передавать usecase `wait: ProjectWeb.Accepted.wait(conn)`:
  без опции usecase не ждёт, и команда отвечает 202 при любом `Prefer`.
- Ответ удаления MUST собирать тот же хелпер — `ProjectWeb.Accepted.written/2` (`conn`, результат
  usecase удаления): ветка 202 у хелпера одна, и её тест покрывает и удаление.
- Ветку `:accepted` проверяет тест usecase, ответ 202 на неё и 204 на `:unchanged` — тест хелпера
  (`19-testing.md`, «Event sourcing»).

```elixir
# плохо — экшен не передал `wait:`: usecase не ждёт, ответ 202 при любом `Prefer`
with {:ok, result} <- Agg.Client.Usecases.take(id, expected, context),
     do: ProjectWeb.Accepted.respond(conn, result, &render_taken/2)

# плохо — свой разбор `Prefer` в экшене: разборы разойдутся
wait = if get_req_header(conn, "prefer") == ["respond-async"], do: :none, else: 5_000

# хорошо — режим из `Prefer`, статус — по результату usecase
with {:ok, result} <- Agg.Client.Usecases.take(id, expected, context, wait: ProjectWeb.Accepted.wait(conn)),
     do: ProjectWeb.Accepted.respond(conn, result, &render_taken/2)

# хорошо — удаление: {id, version} и на 200, и на 202
with {:ok, result} <- Agg.Client.Usecases.delete(id, expected, context, wait: ProjectWeb.Accepted.wait(conn)),
     do: ProjectWeb.Accepted.written(conn, result)

# хорошо — ядро хелпера (`alias Core.Web.Prefer`): режим — из `Prefer`, `Preference-Applied` — по
# итоговому статусу: `Prefer.applied(prefer, max_ms, 200 | 202)`
def wait(conn) do
  case Prefer.mode(prefer(conn), await_timeout_ms()) do
    :respond_async -> :none
    {:wait, timeout} -> timeout
  end
end

def respond(conn, {:projected, view}, render) when is_function(render, 2),
  do: conn |> applied(200) |> render.(view)

def respond(conn, {:accepted, id, version}, _render), do: accepted(conn, id, version)
def respond(conn, :unchanged, _render), do: send_resp(conn, 204, "")
```

## Дедлайн команды

Истёкший дедлайн команды event-sourced агрегата приходит из usecase ошибкой
`%Error{kind: :app, ns: :es, code: :deadline_exceeded}`
(`deps/core/docs/adr/0096-command-outcomes-deadline-as-error.md`).

- Ответ MUST быть 503: такую ошибку разбирает строка `Core.Web.ErrorMapper.map/2` —
  `{503, обёртка ответа, :warning}`. Код обёртки — константа `"service_unavailable"`, текст —
  константа маппера; `message` и `detail` прикладной ошибки наружу MUST NOT: в них идентификатор
  агрегата и прочий контекст команды.
- Уровень лога — `:warning`, и `Core.Web.CriticalError` на нём MUST NOT зваться:
  `FallbackController` и `ErrorJSON` зовут отчёт только на `:error` (`21-observability.md`,
  «Служба учёта ошибок»). `ErrorJSON` на статусе 503 отдаёт прежний `by_status(503)` без записи.
- Своя клоза `map/1` для дедлайна MUST NOT: строка общая для всех приложений, и код ответа —
  часть контракта клиента.
- `Retry-After` MAY ставить приложение; библиотека его не требует и не ставит.

## FallbackController

`FallbackController` таблицы статусов не содержит: он зовёт маппер приложения, отправляет
обёртку ответа, которую вернула таблица, и логирует на её уровне.

- Таблица маппера приложения — чистая функция, проверяемая тестом построчно: свои клозы `map/1`
  перед делегированием в `Core.Web.ErrorMapper.map/2` (`deps/core/docs/rules/10-architecture.md`,
  «Граница HTTP»).
- Доменная ошибка в своей клозе — `Core.Web.Response.error(err)`
  (`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»).
- `%Ecto.Changeset{}` в клозах MUST NOT: репозиторий его не отдаёт
  (`deps/core/docs/rules/13-repos.md`).
- Ошибку, не дошедшую до контроллера (неизвестный маршрут, неразобранное тело, отказ плага,
  непойманное исключение), MUST отдавать той же обёрткой: клиент разбирает ответ одинаково на
  любой ошибке API, и сгенерированный фреймворком формат здесь MUST NOT.
- `ErrorJSON` MUST делегировать `Core.Web.ErrorMapper.by_status/2`; своя карта статусов — MUST
  NOT: таблица «статус → `code`» одна на всех потребителей
  (`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»).
- На уровне `:error` из маппера — критическая ошибка — `FallbackController` приложения со службой
  учёта ошибок MUST звать `Core.Web.CriticalError.report(reason, nil)` и отправлять вместо
  обёртки таблицы `Core.Web.ErrorMapper.critical(error_id: id)`: запись в службу из `map/2`
  нарушила бы CQS, а обёртка 500 с идентификатором собирается в одном месте (ADR-0071). Лог —
  прежний, на уровне таблицы; прочие уровни отправляют обёртку таблицы как есть.
- `ErrorJSON` приложения со службой на статусе 500 MUST звать `report/2` по `reason` и `stack` из
  assigns и отдавать `by_status(500, error_id: id)`; прочие статусы, 503 в том числе, — прежний
  `by_status(status)` без записи: это не критическая ошибка.
- Опция `critical_message:`, которую маппер приложения передаёт в `map/2`, MUST передаваться и в
  `critical/1` и `by_status/2`: иначе текст 500 расходится между точками ответа. В примерах ниже
  маппер шаблон не меняет.
- Забытая точка — ответ 500 без записи и без идентификатора; приложение без службы (`:sentry` не
  подключён) обе точки не меняет. Конфигурация SDK —
  `21-observability.md`, «Служба учёта ошибок».
- Плаг `render_error:` у `OpenApiSpex.Plug.CastAndValidate` MUST отвечать через
  `Core.Web.ErrorMapper.cast_errors/2` (`{422, обёртка ответа, nil}`); свой код, своя склейка
  нарушений или формат ошибок OpenApiSpex по умолчанию — MUST NOT: форма 422 одна на всех
  потребителей (ADR-0068).

```elixir
# плохо — всё, кроме 404, уходит кодом сбоя сервера
def render("404.json", _assigns), do: Response.error(:not_found, "Not Found")
def render(_template, _assigns), do: Response.error(:internal_error, "Internal Server Error")

# хорошо
def render(_template, %{status: status}), do: Core.Web.ErrorMapper.by_status(status)
```

```elixir
# плохо — свой отчёт: при асинхронной отправке id берётся из процесса, а там id прошлого запроса
# keep-alive соединения
Sentry.capture_message("ошибка API: #{inspect(reason)}", result: :none)

error_id =
  with {id, _source} <- Sentry.get_last_event_id_and_source(),
    do: id

# хорошо — ProjectWeb.FallbackController со службой учёта ошибок
def call(conn, {:error, reason}) do
  {status, body, level} = ProjectWeb.ErrorMapper.map(reason)
  log(level, reason)

  error_id =
    if level == :error,
      do: Core.Web.CriticalError.report(reason, nil)

  payload =
    if error_id,
      do: Core.Web.ErrorMapper.critical(error_id: error_id),
      else: body

  conn
  |> put_status(status)
  |> json(payload)
end
```

```elixir
# хорошо — ProjectWeb.ErrorJSON со службой учёта ошибок
def render(_template, %{status: 500, reason: reason, stack: stack}),
  do: Core.Web.ErrorMapper.by_status(500, error_id: Core.Web.CriticalError.report(reason, stack))

def render(_template, %{status: status}), do: Core.Web.ErrorMapper.by_status(status)
```

```elixir
# ProjectWeb.Plugs.CastError — render_error: у CastAndValidate; conn останавливает сам CastAndValidate
def init(errors), do: errors

def call(conn, errors) do
  {status, body, _level} = Core.Web.ErrorMapper.cast_errors(List.wrap(errors))

  conn
  |> put_status(status)
  |> json(body)
end
```

## Schemas

- Только контракт HTTP request/response; смешивать с domain-struct и Ecto-схемой MUST NOT.
- Схема обёртки ответа, страницы и ошибки — `Core.Web.Response.Schema` (`success/0,1`, `page/1`,
  `error/0`), схема данных эндпоинта — её аргументом. Своя схема обёртки, страницы или ошибки —
  хелпер, модуль ответа на операцию, компонент под `allOf` — MUST NOT: копия расходится с тем, что
  пишет `Core.Web.Response`, молча (`deps/core/docs/rules/10-architecture.md`,
  «OpenAPI-схемы wire»).
- Схема события страницы событий и его сведений — «Событие страницы событий», «Сведения событий».
- Составная схема (`anyOf` / `oneOf`), ветвь которой выбирает поле значения, SHOULD подниматься на
  объект с этим полем и нести `discriminator`: `propertyName` — поле, `mapping` — его значение →
  схема объекта. Без discriminator OpenApiSpex проверяет все ветви, и
  `Core.Web.ErrorMapper.cast_errors/2` отдаёт на путь составной схемы один элемент `"any_of"` /
  `"one_of"` без нарушений внутри: какая ветвь своя, библиотека не знает (ADR-0068). Составная
  схема без discriminator MAY там, где ветвь задаёт сама форма значения (`integer | "*"`).

  ```elixir
  # плохо — ветвь выбирает соседний `code`, а 422 знает только, что `payload` не подошёл
  %Schema{
    type: :object,
    properties: %{code: %Schema{type: :string}, payload: %Schema{anyOf: payloads}}
  }

  # хорошо — по схеме элемента на код, discriminator по `code`: нарушения — из своей нагрузки
  %Schema{
    type: :object,
    oneOf: [ItemA, ItemB],
    discriminator: %OpenApiSpex.Discriminator{
      propertyName: "code",
      mapping: %{"a" => "ItemA", "b" => "ItemB"}
    }
  }
  ```

- Значения справочников берутся из самого enum (`Enum.map(Status.values(), …)`), а не
  выписываются строками: иначе список разойдётся с доменом.
- Форма, повторяющаяся в нескольких ответах, объявляется отдельной схемой и подключается
  **модулем**: в спецификации появляется ссылка, а не копия.
- Примеры тел в спецификации MUST проходить валидацию своих схем — ратчетом, а не на глаз
  (`19-testing.md`).

## Presenters

| Concern | Convention |
|---|---|
| Ключи | camelCase (`Core.Web.Keys.camelize/1,2`) |
| Представление | `OutCodec.dump(view)` — формат задаёт `<Aggregate>.View.Codec` |
| Агрегат | `OutCodec.dump(agg)` либо ручной маппинг полей под форму API |
| События | презентера нет: `to_wire/2` модуля с `use Core.Web.Event` («Событие страницы событий») |
| Страница | презентер отдаёт **один** элемент; `%{items, total}` собирает `Response.page_data/2` |

- Читающие usecases отдают **представление**, а не агрегат: на read-пути презентер агрегаты не
  трогает (`13-repos.md`).
- Форматировать даты, идентификаторы и суммы руками в презентере MUST NOT: формат разъедется
  с агрегатным путём.
- Ключи, которые задаёт не приложение (значения справочника, заголовки клиента), MUST NOT
  камелизоваться: переименованный ключ уйдёт потребителю чужим. Такие поддеревья выводятся
  из общей камелизации через `except:`.
- Публичный API презентера — `to_map/1`, при необходимости сокращённая форма для вложенных
  ссылок. Больше одной формы на ресурс без нужды не заводить: расхождение форм — расхождение
  контракта.

### Событие страницы событий

Действует, если приложение отдаёт страницу событий агрегата.

Событие страницы событий MUST дампиться модулем приложения с `use Core.Web.Event`
(`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»). Страницу собирает предпочтительно
`to_wire_page/2`: словарь ссылок страницы (`Core.Labels.Refs.get/2`) функция собирает сама со всей
страницы. Конверт — по-прежнему `Response.page_data/2`, для готовой wire-формы элемента — с
identity. `to_wire/2` со словарём остаётся для точечной сборки одного элемента и правки его
результата. Свой презентер события MUST NOT: поля, их имена, camelCase нагрузки и форма автора —
контракт клиента, общий для всех приложений, и ручная копия расходится с ним молча.

Схема события — тот же модуль с `use Core.Web.Event`: с `open_api_spex` он и есть схема события, а
страница событий описывается `Response.Schema.page(ProjectWeb.Schemas.Event)`. Ручная схема события
и ручная схема страницы событий MUST NOT: схема и дамп заданы одним объявлением, копия расходится
с
дампом молча. Схема ссылки на учётную запись — `user_ref: [schema:]` того же `use`.

Точечная правка результата `to_wire/2` MAY — например, скрыть нагрузку отдельного события. Подмену
строк-id в машинной нагрузке ссылками `to_wire/2` не делает: имена для человека — в сведениях
события.

ПДн-значение ПДн-места `to_wire/2` отдаёт сам (`deps/core/docs/rules/23-personal-data.md`,
«Уничтоженное ПДн-значение»): живое — открытым wire-значением, уничтоженное — `{"$destroyed": true}`
по пути места в `payload` и сведением вида `destroyed` с подписью, без `value`, в сведениях. Права
на ПДн MUST проверить usecase страницы событий: `to_wire/2` их не проверяет и отдаёт значение
всякому, кому экшен отдал страницу. Скрыть ПДн от клиента без права — точечная правка результата
`to_wire/2`, а не свой дамп: `Jason.encode` дампа кодека мимо `to_wire/2` на маркере ПДн-значения
отказывает.

```elixir
# плохо — свой презентер события; на событии с ПДн-полем Jason.encode отказывает на маркере
fields = event |> OutCodec.dump() |> Core.Es.Event.Codec.to_fields()
%{id: fields.id, aggregateId: fields.aggregate_id, payload: Keys.camelize(fields.payload)}

# плохо — своя схема события
defmodule ProjectWeb.Schemas.Event do
  OpenApiSpex.schema(%{title: "Event", type: :object, properties: %{id: %Schema{type: :string}, ...}})
end

# хорошо — один модуль на приложение: дамп и схема
defmodule ProjectWeb.Schemas.Event do
  use Core.Web.Event,
    codec: Project.Codec.External,
    user_ref: [
      dump: &ProjectWeb.Presenters.User.ref/2,
      schema: ProjectWeb.Schemas.UserRef
    ]
end

with {:ok, wire} <- Event.to_wire_page(page, context),
     do: json(conn, Response.success(Response.page_data(wire, & &1)))

# в operation/2
responses: [ok: {"События", "application/json", Response.Schema.page(ProjectWeb.Schemas.Event)}]

# точечная правка — приватный хелпер экшена, а не презентер
json(conn, Response.success(Response.page_data(page, &event_to_wire(&1, refs))))

defp event_to_wire(%Order.Event.FileStored{} = event, refs),
  do: %{Event.to_wire(event, refs) | payload: nil}

defp event_to_wire(event, refs), do: Event.to_wire(event, refs)
```

### Сведения событий

Действует, если приложение отдаёт сведения событий (`11-domain.md`, «Подписи»).

Название и сведения события MUST уходить на wire тем же модулем события страницы событий — с
`use Core.Web.Event, labels: true` (`deps/core/docs/rules/11-domain.md`, «Wire сведений»): его
`to_wire/2` отдаёт `title` и `details` рядом с полями события, а его схема с `open_api_spex` —
схему сведений вложенным модулем `ProjectWeb.Schemas.Event.Detail`. Свой обход сведений в
презентере и ручная схема сведений MUST NOT: вид строкой, число строкой и форма ссылки — контракт
клиента, общий
для всех приложений, и ручная копия расходится с ним молча.

```elixir
# плохо — свой дамп сведений в презентере
%{title: title, details: Enum.map(details, &dump_detail(&1, refs))}

# хорошо — сведения включены в событие страницы событий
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

## Проверки живости и готовности

Liveness и readiness отдаёт `Core.Web.HealthPlug` в эндпоинте приложения: `/health` — `200` без
проверок, `/ready` — `SELECT 1` по каждому репозиторию с таймаутом, `200` либо `503`
(`deps/core/docs/rules/10-architecture.md`, «Граница HTTP»).

- Плаг MUST стоять в `ProjectWeb.Endpoint` до `Plug.Telemetry` и `Plug.Parsers`: проба раз в
  несколько секунд не идёт в request-лог и не проходит пайплайны роутера с аутентификацией.
- `repos:` эндпоинт MUST NOT передавать: репозитории плаг берёт из `:ecto_repos` приложения сам.
  Список в эндпоинте — ссылка web на `DAO` (`20-agreements.md`, «Алиасы приложения») и копия
  `:ecto_repos`: без одного из репозиториев readiness пустит трафик к приложению, которое не может
  писать.
- Проба, которая перезапускает контейнер (liveness), — `/health`; проба, по которой пускают трафик
  и ждут готовности соседи (`depends_on: condition: service_healthy` у compose, балансировщик), —
  `/ready`. Liveness на `/ready` MUST NOT: недоступная база перезапускала бы здоровое приложение
  по кругу.
- Свой контроллер или маршрут роутера с запросом в базу ради проверки — MUST NOT: без таймаута
  проба виснет вместе с пулом, а ответ расходится с плагом библиотеки.

```elixir
# плохо — проверка в роутере: за аутентификацией и Plug.Telemetry, запрос без таймаута
get "/health", HealthController, :show

# хорошо — lib/project_web/endpoint.ex
plug Core.Web.HealthPlug
plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
```

```yaml
# хорошо — compose.yml: сервис готов, когда отвечает база
healthcheck:
  test: ["CMD", "wget", "-qO-", "http://localhost:4000/ready"]
```

## Связанные правила

- Usecases и слои — `10-architecture.md`
- Prim и `Version` на входе — `11-domain.md`
- Ошибки на границе — `12-errors.md`
- Представления read-пути — `13-repos.md`
- Тесты контроллеров и примеров спецификации — `19-testing.md`
- Служба учёта ошибок — `21-observability.md`; отчёт о критической ошибке —
  `deps/core/docs/rules/21-observability.md`
