# 14: Тема 15 — web API (ярус потребителя)

**What to build:** Нормы поверхности API, конверта ответа, маппинга ошибок, версий, OpenAPI и
операционной обёртки сверены с кодом `Core.Web.*`, app/12, app/21, app/23 и фикстурой-потребителем;
протухшие факты и обещания проверок устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Статусы, константный текст 401, свои клозы `map/1` и состав `data.errors` сверены с основным ярусом темы 12 и кодом.
- [x] Версии API, ресурсы, вложенные ресурсы и OpenAPI-схемы не противоречат `Core.Web.*`.
- [x] Нормы ПДн и трейсов на границе согласованы с app/21 и app/23.
- [x] Ссылки на app/12, app/21, app/23 и основной ярус живы.
- [x] Находки — в этом тикете (`## Findings`), спорное — в `## Decisions`; правка app-яруса
  отмечена в `## CHANGELOG`.
- [x] `make rules-check` зелёный.

## Findings

| ID | Файл:строка | Класс | Серьёзность | Находка и решение | Статус |
|---|---|---|---|---|---|
| 14-01 | `docs/rules/app/15-web-api.md:74` | протухший факт | низкая | В раскладке остался `response.ex` — модуль `MyAppWeb.Response` устарел (`app/00-index.md`, «Версия библиотеки»), в таблице ролей его нет, `boundary_lint` его не знает; убран. | починено |
| 14-02 | `docs/rules/app/15-web-api.md:270-276` | протухший факт | средняя | Возвраты usecase названы без `{:ok, ...}`, тогда как `app/10-architecture.md`, «Usecases», и `app/00-index.md` дают `{:ok, {:projected, view}}`, `{:ok, {:accepted, id, version}}` и `{:ok, :unchanged}`; приведено к ним. | починено |
| 14-03 | `docs/rules/app/15-web-api.md:258` | правило ↔ код | низкая | Для `respond-async, wait=0` `Core.Web.Prefer.applied/3` возвращает обе константы через запятую; таблица писала `respond-async` / `wait=0`; исправлено на `respond-async, wait=0`. | починено |
| 14-04 | `docs/rules/app/15-web-api.md:143-144` | битая ссылка | низкая | Уровень лога причины 401 (`Logger.debug`) приписан app/12; там этой нормы нет — она в `10-architecture.md`, «Граница HTTP» (уже указан выше); ссылка убрана. | починено |
| 14-05 | `docs/rules/app/15-web-api.md:357` | битая ссылка | низкая | Норма «`Ecto.Changeset` наружу не выходит» лежит в `13-repos.md`, «Generic `use Core.Repo.Pg`» основного яруса, а не в app/13; путь исправлен на `deps/core/docs/rules/13-repos.md`. | починено |
| 14-06 | `docs/rules/app/15-web-api.md:291-292` | коллизия норм | средняя | Экшен любой команды обязан был передавать `wait:`, но команда без read-модели `wait:` не принимает (`app/10-architecture.md`, «Usecases»); обязанность сужена до команды с read-моделью. | починено |
| 14-07 | `docs/rules/app/15-web-api.md:336-381` | — | — | Сверка: статусы 401/422/500/503, константный текст 401, свои клозы `map/1`, состав `data.errors` и `ErrorJSON` совпадают с `10-architecture.md`, `12-errors.md` и `lib/core/web/error_mapper.ex`; отклонений нет. | не дефект |
| 14-08 | `docs/rules/app/15-web-api.md:19-37,442-481` | — | — | Сверка: версии, ресурсы, вложенные ресурсы, `Response.Schema`, `Params.Schema` и `ApiSpecCase` совпадают с `lib/core/web/**` и `boundary_lint`; отклонений нет. | не дефект |
| 14-09 | `docs/rules/app/15-web-api.md:504-531,569-593` | — | — | Сверка ПДн и трейсов: ПДн-поведение `to_wire/2` и проверка прав usecase совпадают с `23-personal-data.md` и `lib/core/web/event.ex`; своих span'ов граница не заводит и app/21 не противоречит. | не дефект |
| 14-10 | `docs/rules/app/15-web-api.md:1-637` | — | — | Вендор-специфичных имён и путей нет: только `MyApp*`, `Core.*` и прикладные зависимости в примерах. | не дефект |

## CHANGELOG

Правка app-яруса (`docs/rules/app/15-web-api.md`) — пункт в «Не выпущено», раздел «Новое»:

```markdown
- **Уточнения в `app/15-web-api.md`: возвраты usecase, `wait:` и раскладка web.** Возвраты
  event-sourced usecase названы с `{:ok, ...}`, как в `app/10-architecture.md`, «Usecases»;
  `wait:` передаёт экшен команды с read-моделью (команда без неё опции не принимает);
  `Preference-Applied` для `respond-async, wait=0` — `respond-async, wait=0`; из раскладки убран
  устаревший `MyAppWeb.Response`; ссылки на уровень лога 401 и `%Ecto.Changeset{}` ведут в
  основной ярус. Правка кода потребителя не требуется.
```

## Answer

Сверены `docs/rules/app/15-web-api.md` с `lib/core/web/**`, `lib/core/error.ex`,
`docs/rules/10-architecture.md`, `12-errors.md`, `13-repos.md`, app/10, app/12, app/19, app/21,
app/23, ADR-0030/0031/0039/0051/0055/0062/0065/0068/0071/0081/0096 и `boundary_lint`.

Починено шесть находок: убран устаревший `MyAppWeb.Response` из раскладки; возвраты usecase
приведены к `{:ok, ...}`, как в app/10; `Preference-Applied` для `respond-async, wait=0` назван
обеими константами; `wait:` требуется только у команды с read-моделью; две ссылки, ведущие не в
тот файл, исправлены. Сверки статусов, конверта, OpenAPI и ПДн отклонений не дали.

`CHANGELOG.md` не менялся — готовый пункт в `## CHANGELOG`. Код библиотеки и фикстура-потребитель
не менялись. `make rules-check` — 26 файлов, нарушений нет.
