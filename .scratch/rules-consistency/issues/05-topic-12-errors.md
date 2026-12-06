# 05: Тема 12 — ошибки

**What to build:** Нормы `%Error{}` (`:domain` / `:app`), каталогов ошибок, cause-цепочек, множества
ошибок и защиты секретов сверены с кодом, ADR-0021, ADR-0067, ADR-0071 и соседними темами;
протухшие коды и формулировки устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Коды и пространства имён, которые ставит библиотека, совпадают с кодом; контракт каталога
  агрегата не противоречит сборке.
- [x] Cause-цепочки, `wrap` / `has?` / `format_chain`, множество ошибок и вывод `kind` сверены
  с ADR-0021 и кодом.
- [x] Правила `detail`, `sensitive` и `personal` не противоречат теме 23; состав `data.errors`
  на границе сверен с app/15.
- [x] Нет дублей с темами 11, 21, 23; ссылки на них живы.
- [x] Вендор-специфичных имён и путей нет; правка app-яруса отмечена в `## CHANGELOG`.
- [x] `make rules-check` зелёный.

## Findings

| ID | Файл:строка | Находка | Класс | Серьёзность | Статус |
|---|---|---|---|---|---|
| 05-01 | `docs/rules/12-errors.md:33` | `CompileError` приписан литеральному `message` у `Error.many`: макрос проверяет только ключи, пустой `message` доменного контейнера даёт `ArgumentError` при сборке. Формулировка исправлена. | протухший факт | средняя | починено |
| 05-02 | `docs/rules/12-errors.md:89-91` | Дубль нормы с 11 и 23: механизм `personal: true` (`inspect/1`, `Error.detail`, read-путь, оба флага, `load_composite/3`) повторял 11 и 23; оставлен указатель на 23. | дубль нормы | средняя | починено |
| 05-03 | `docs/rules/12-errors.md:134` | `Error.has?/2` с пустым критерием — `FunctionClauseError`, а не `ArgumentError`; таблица исправлена. | протухший факт | низкая | починено |
| 05-04 | `docs/rules/12-errors.md:293-295` | Каталог описан как `ns/0` и `domain/4`, а сборка зовёт `domain/3` (`Core.Helper.Opts.error_code!/3`); исправлено: `domain/3` обязателен, `domain/4` — MAY. | правило ↔ код | высокая | починено |
| 05-05 | `docs/rules/12-errors.md:321-323` | В `source:` отказа `:version_mismatch` не назван `:address` — чтение на версии `get_at` / `get_many_at`; добавлен. | протухший факт | низкая | починено |
| 05-06 | `docs/rules/12-errors.md:375-388` | Таблица `ns` неполна: нет `Core.Codec.Plugin.Variants` (`:invalid_value`, `:unknown_tag`), у `Fields` не назван `:sealed_personal_value`, нет внутреннего `Core.Es.Personal` (`:already_written`); строки добавлены. | неполнота | средняя | починено |
| 05-07 | `docs/rules/12-errors.md:350-353` | Колонка «Модуль-источник» смешивала компонент и поле `module` (коды `Step`, `Lease` созданы не модулем из строки); переименована в «Компонент», добавлено пояснение. | протухший факт | низкая | починено |
| 05-08 | `docs/rules/12-errors.md:401-402` | «Связанные правила» не вели на 21 и 23, хотя файл на них опирается; ссылки добавлены. | битая ссылка | низкая | починено |
| 05-09 | `docs/rules/app/12-errors.md:3-5` | Область ограничена `lib/my_app/domain/**/errors.ex`, а каталоги живут ещё в `MyAppIngest.Errors`, `MyApp.Authz.Errors` и подсистемах; расширена до `<Owner>.Errors`. | протухший факт | средняя | починено |
| 05-10 | `docs/rules/app/12-errors.md:35-39` | Норма «коды библиотеки в каталогах MUST NOT дублировать» противоречит обязательным кодам репозиториев (`:not_found`, `:version_mismatch`); добавлено исключение для них. | коллизия норм | средняя | починено |
| 05-11 | `docs/rules/app/12-errors.md:56-68` | Каталог описан как `domain/3,4`, пример — 4-арная клоза, а сборка требует `domain/3`; базовой названа `domain/3`, `domain/4` — MAY. | правило ↔ код | средняя | починено |
| 05-12 | `docs/rules/app/12-errors.md:81-83` | Дубль норм `sensitive` / `personal`, колонок и чек-листа с main 12 и 23; оставлены указатели, app-нормы (ключи, презентер) сохранены. | дубль нормы | средняя | починено |
| 05-13 | `docs/rules/app/12-errors.md:117-119` | `mode: :savepoint` — не опция ни одного API библиотеки; реальный шов — `Core.Helper.Savepoint.run/2`; исправлено. | протухший факт | высокая | починено |
| 05-14 | `docs/rules/12-errors.md:160-167` ↔ `lib/core/result.ex:152-172` | `Result.traverse_all/2` в коде собирает любой `reason`, тест `collects a non-Error reason as is` это фиксирует, а `@spec` и свод обещают `[Error.t()]`. Код не правился — отдельный заход по `lib/core/result.ex`. | правило ↔ код | низкая | отдельный заход |
| 05-15 | `docs/adr/0021-multi-error-as-field.md:70-71` | ADR-0021 в «Решении» говорит о `Response.error/2,3` с clause на `[String.t()]` и `:domain_error`; в коде `Response.error/1` принимает `%Error{}`, `:domain_error` нет. ADR историчен, норма 12 совпадает с кодом. | правило ↔ ADR | низкая | не дефект |

## CHANGELOG

Правка app-яруса (`docs/rules/app/12-errors.md`) — пункт в «Не выпущено», раздел «Новое»:

- **Свод приложения: уточнены каталоги ошибок и savepoint пакетной записи.** В
  `deps/core/docs/rules/app/12-errors.md` каталог агрегата описан как `ns/0` и обязательный
  `domain/3` (`domain/4` — текст на call site); обязательные коды репозиториев не считаются
  дублем библиотечных; область каталогов — `<Owner>.Errors`, включая `MyAppIngest.Errors`;
  разметка `sensitive:` / `personal:` и чек-лист сведены к ссылкам на `12-errors.md` и
  `23-personal-data.md`; пропуск строки с отвергнутым constraint идёт через
  `Core.Helper.Savepoint.run/2` — опции `mode: :savepoint` в API нет. Правка кода потребителя
  не требуется.

## Answer

Тема 12 сверена с кодом, ADR-0021/0067/0071 и темами 11, 21, 23, app/15.

- **Коды и `ns`.** Все `Error.domain/1,2`, `Error.app/1,2` и `Error.many` в `lib/` сверены
  построчно. Таблица `ns` дополнена `Core.Codec.Plugin.Variants`, `:sealed_personal_value` у
  `Core.Codec.Plugin.Fields` и внутренним `Core.Es.Personal` (`:already_written`); колонка
  «Компонент» отделена от поля `module`. `ns` репозиториев строит каталог приложения; таблица
  не пересекается с `:form` / `:billing` из примеров.
- **Каталог агрегата.** Сборка (`Core.Helper.Opts.error_code!/3`, `Core.Repo.Pg.errors!/1`,
  `Repo.Pg.StateStored`, `Core.Es.KeyReservation.declarations!/4`) требует `domain/3` и
  `domain(_, code, nil)` на каждый обязательный код; `domain/4` — только вариант с текстом.
  Обязательные коды: `:not_found`, `:version_mismatch`, `:incomplete_result`, `:no_ids`,
  `constraint_errors:` и `code:` модулей `key_reservations:` — совпадают с таблицей.
- **Cause-цепочки и множество.** `wrap/2` (в конец цепочки), `unwrap/1`, `root/1`, `chain/1`,
  `has?/2`, `find/2`, `format_chain/1`, `messages/1`, `Exc.message/1` и `Result.traverse_all/2`
  сверены с ADR-0021; `kind` выводится по слабейшему звену, состав плоский и непустой, контейнер
  не бывает причиной, обход читает только цепочку. Исправлены пустой критерий `has?/2` и
  механизм проверки `message` у `Error.many`. Расхождение `traverse_all/2` с `@spec` — 05-14,
  отдельный заход по коду.
- **HTTP и `data.errors`.** `ErrorMapper.map/2` и `Response.error/1` совпадают с 12 и app/15:
  доменные строки отдают `"<ns>/<code>"` и состав в `data.errors`; 401 и 500 — константы, текст
  элементов не показывается; 500 дополняется только `error_id` (`message` и `data.errorId`).
  `FallbackController` состав не собирает.
- **Секреты и ПДн.** Механика `sensitive:` / `personal:`, `redact: true`, `inspect/1` и
  `Error.detail` совпадает с 11 и 23. Дубль механизма `personal: true` удалён из 12 (указатель
  на 23), app/12 сведён к указателям и app-нормам (ключи конфигурации, презентер).
- **Дубли и ссылки.** Дублей с 11/21/23 не осталось; ссылки на разделы 11, 21, 23, app/15 и
  ADR-0021/0067/0071 живые. ADR-0021 содержит историческую деталь реализации (`Response` и
  `:domain_error`) — 05-15, не дефект нормы.
- **Проверка.** `make rules-check` — 26 файлов, нарушений нет. `mix test` не запускался: в
  worktree нет `deps`; правка только в docs. Код библиотеки и `CHANGELOG.md` не менялись.
