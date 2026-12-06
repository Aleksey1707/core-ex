# 03: Тема 10 — архитектура

**What to build:** Нормы границ библиотеки, `Core.Config`, optional-клиентов брокеров и HTTP-границы
сверены с кодом, ADR-0004 и ADR-0006 и соседними темами; протухшие факты и коллизии устранены,
поведенческие расхождения с кодом записаны в реестр.

**Blocked by:** 01

**Status:** resolved

- [x] Упоминания модулей, опций, путей и make-целей существуют и названы так же, как в коде.
- [x] Исключение `Core.Config.repo!/1` совпадает с ADR-0006 и записью `DEBT.md`; других чтений app-env норма не допускает.
- [x] Адаптеры брокеров и optional-клиенты сверены с кодом и `make compile-no-optional`; wire-формат не приписан чужому слою.
- [x] HTTP-граница и `Core.Web.ErrorMapper` сверены с темой 12 и app/15: статусы, константный текст 401, свои клозы `map/1`.
- [x] Нет дублей норм с темами 12, 21, 23; ссылки на них ведут на актуальные разделы.
- [x] Находки в `## Findings`, спорное — в `## Decisions`; правка app-яруса отмечена в `## CHANGELOG`.
- [x] `make rules-check` зелёный.

## Findings

| ID | Файл:строка | Находка | Класс | Серьёзность | Статус |
|---|---|---|---|---|---|
| 03-01 | `docs/rules/10-architecture.md:45-56` | «Значения `Core.Config` резолвятся в рантайме» и «доступ к app-env целиком живёт в `Core.Config`» не называют исключение `repo!/1` и смешиваются с чтением по переменной (`Mq.Stream.Credentials.from_env/2`); формулировка и ссылки ADR-0006/`DEBT.md` исправлены | коллизия норм | средняя | починено |
| 03-02 | `docs/rules/10-architecture.md:62-64` | `outbox_repo/0` зовётся в `Core.Es.Store.Write.append/4`, а не прямо в `Repo.Pg.StateStored` / `Es.Aggregate.Repo.Pg`; атрибуция исправлена | протухший факт | низкая | починено |
| 03-03 | `docs/rules/10-architecture.md:75-76` | Тест снимает только `codec` и `dao`, а не «ключи `:core`»; текст проверки уточнён | «Проверяется:» | низкая | починено |
| 03-04 | `docs/rules/10-architecture.md:126-128` | `Mq.PromEx` не ссылается статически на `Mq.Stream.Reader` / `Mq.Kafka.Reader`; пример заменён перечнем `no_warn_undefined` из `mix.exs` | протухший факт | низкая | починено |
| 03-05 | `docs/rules/10-architecture.md:227-229` | `map/2` и `by_status(401)` собирают 401 частной сборкой, а не вызовом `unauthorized/1`; формулировка исправлена | протухший факт | низкая | починено |
| 03-06 | `docs/rules/10-architecture.md:240-244` | `map/2` и `by_status(500)` собирают 500 частной сборкой, а не вызовом `critical/1`; формулировка исправлена | протухший факт | низкая | починено |
| 03-07 | `docs/rules/10-architecture.md:248` | Норма о составе `Error.many` в `data.errors` дословно дублирует `12-errors.md`, «Состав на границе HTTP»; оставлена ссылка | дубль нормы | средняя | починено |
| 03-08 | `docs/rules/10-architecture.md:255-257` | В перечне атомных констант границы пропущен `"service_unavailable"` (503 дедлайна); добавлен | протухший факт | низкая | починено |
| 03-09 | `docs/rules/app/10-architecture.md:16-17` | `TagsCase` без пространства имён не модуль; назван `Core.Es.Event.TagsCase` | протухший факт | низкая | починено |
| 03-10 | `docs/rules/app/10-architecture.md:23` | `Prim.{Internal,External}` и `{Internal,External}` — сокращения, не имена модулей; записаны `MyApp.Codec.Prim.*` и `MyApp.Codec.*` | протухший факт | низкая | починено |
| 03-11 | `docs/rules/app/10-architecture.md:363` | «Всё, что библиотека знает о приложении» противоречит подменам под `:my_app` ниже; заменено на «требует» | коллизия норм | средняя | починено |
| 03-12 | `docs/rules/DEBT.md:12` | DEBT называет `repo!/1` единственным чтением app-env потребителя, но `Core.Config.ecto_repos/0` читает `:ecto_repos` приложения (`Core.Web.HealthPlug`); `README.md:169` повторяет «единственное место» | правило ↔ DEBT | средняя | в журнал решений |
| 03-13 | `docs/adr/0004-mq-wire-format-belongs-to-adapter.md:49` | Последствие «Kafka только на запись» устарело: есть `Core.Mq.Kafka.Reader` и ADR-0033/0034; тема 10 называет Reader, как в коде — не дефект правила, ADR историчен | правило ↔ ADR | низкая | не дефект |

## Decisions

### 03-12: второе чтение app-env потребителя в `Core.Config`

- **Находка:** `docs/rules/DEBT.md:12` называет `Core.Config.repo!/1` единственным исключением
  главного инварианта, но `Core.Config.ecto_repos/0` читает `Application.fetch_env!(otp_app(), :ecto_repos)`
  на каждой пробе readiness; `README.md:169` повторяет «единственное место».
- **Варианты:** (a) расширить запись `DEBT.md` и `README.md` вторым чтением `ecto_repos/0`;
  (b) считать `:ecto_repos` стандартным ключом Ecto вне инварианта и не менять текст;
  (c) убрать `ecto_repos/0` и требовать `repos:` у `Core.Web.HealthPlug` — противоречит
  `deps/core/docs/rules/app/15-web-api.md`, «Проверки живости и готовности».
- **Рекомендация:** (a): чтение намеренное (readiness берёт репозитории из `:ecto_repos`, чтобы
  список не разошёлся), код не меняется; DEBT и README называют оба чтения.
- **Цена:** формулировка инварианта перестаёт быть односложной; DEBT растёт на строку.
- **Решение пользователя:** —

## CHANGELOG

### Новое

- **Уточнения в своде `app/10-architecture.md`.** `TagsCase` назван `Core.Es.Event.TagsCase`;
  Prim-профили и entity-фасады — полными именами `MyApp.Codec.Prim.{Internal,External}` и
  `MyApp.Codec.{Internal,External}`; «всё, что библиотека знает о приложении» заменено на
  «требует» — обязательные ключи лежат под `config :core`, подмены — под `:my_app`. Правка кода
  потребителя не требуется.

## Answer

Тема 10 сверена с кодом, ADR-0004/0006 и темами 12, 21, 23, app/15.

- **Границы и `Core.Config`.** `repo!/1` разворачивается в `Application.compile_env/3` по
  `otp_app:` — совпадает с ADR-0006 и `DEBT.md`; в норме явно названы исключение и чтение по
  переменной (`Mq.Stream.Credentials.from_env/2`). Линтер `boundary_lint.exs` (правила 1–3) и
  `test/core/macro_config_test.exs` сверены; тест снимает `codec` и `dao`.
- **Адаптеры и optional-клиенты.** `:rabbitmq_stream` и `:brod` — `optional: true`; условные
  модули под `Code.ensure_loaded?/1` (`Stream.Reader` — `RabbitMQStream.OsirisChunk`,
  `Stream.Connection` — `RabbitMQStream.Connection`, Kafka writer/reader — `:brod`);
  `Stream.Writer`, `Kafka.Migration`, `Kafka.Reader.Store` и DLQ безусловны;
  `no_warn_undefined` в `mix.exs` называет `Core.Mq.Stream.Reader`, `Core.Mq.Kafka.Writer`,
  `Core.Mq.Kafka.Reader`. `make compile-no-optional` прошёл. Wire-формат: `Mq.Message` —
  внутренняя модель, `Stream.Codec` — JSON с base64, Kafka — нативно, DLQ — `bytea` таблицы
  `mq_dlq`; ADR-0004.
- **HTTP.** Таблица `Core.Web.ErrorMapper.map/2` совпадает с кодом построчно: 412/403/503,
  `kind: :domain` → 400, 401 — константы `"not_authorized"` и `unauthorized_message`, 500 и
  прочее — `critical/1` с `error_id`; состав `Error.many` вынесен в тему 12. Свои клозы `map/1` —
  до делегирования (app/15, «FallbackController»); 401 плага — через `unauthorized/1`; дедлайн
  503 и отчёт `CriticalError` — app/15 и тема 21.
- **Дубли и ссылки.** Удалён дубль нормы о составе `Error.many` с темой 12; нормативных дублей
  с темами 21 и 23 нет (21 — указатель на условную сборку, 23 — детали KEK при контракте в 10).
  Ссылки на разделы 11/12/13/20/21/22/23 и app/15 проверены по заголовкам.

Проверки: `make rules-check` — 26 файлов, нарушений нет; `mix test test/scripts/rules_lint_test.exs`
— 24 passed; `make compile-no-optional` — успешно. В worktree не было `deps`, выполнен
`mix deps.get`; тестовая инфраструктура не требовалась.
