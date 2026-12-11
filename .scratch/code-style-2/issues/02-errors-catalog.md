# 02: Каталог ошибок

**What to build:** Форма каталога ошибок в `docs/rules/app/12-errors.md` (раздел «Каталоги
агрегатов») и перевод reference `Orders.Errors` на неё. Каталог с доменными кодами MUST объявлять
`domain/3` и `domain/4`; `domain/4` — default head `def domain(module, code, detail, message \\ nil)`,
не делегирующая клоза. Каждая клоза принимает `message` и использует `message || "текст"`. Один
`@doc` и `@spec` на арность; `@ns` — атрибут. `Error.domain` / `Error.app` вызывает только приватный
helper (`domain_error/4`, `app_error/4`, `app_error/3`); `app/3` — есть модуль-источник, `app/2` —
нет. Сборка продолжает звать `domain/3`, пропущенный код остаётся `FunctionClauseError`.

Контекст: `.scratch/code-style-2/spec.md`, «Solution» п. 2, «Implementation Decisions / Каталог
ошибок», «User Stories» 5–17.

**Blocked by:** 01

**Status:** resolved

- [x] `docs/rules/app/12-errors.md`, «Каталоги агрегатов»: форма `domain/3,4`, `message || "текст"`,
      стабильность текста, `app/3` / `app/2`, один `@doc`/`@spec` на арность, `@ns` атрибутом,
      helper'ы после `# ---`, запрет `@type code` и catch-all.
- [x] `docs/rules/12-errors.md`: контракт `domain/3` и проверка кодов не меняются; ссылка на
      app-ярус при необходимости.
- [x] Reference `Orders.Errors`: `@ns`, `domain/3,4`, helper `domain_error/4`, `@doc` на функцию,
      без per-code `@spec`; `app`-клозы не добавляются.
- [x] `Helper.Opts.error_code!/3` и вызовы `domain/3` не меняются; пропущенный код — `FunctionClauseError`.
- [x] Запись в `CHANGELOG.md` тем же коммитом.
- [x] `make` и `make reference-check` зелёные.

## Answer

`docs/rules/app/12-errors.md`, «Каталоги агрегатов»: `domain/3` + default head `domain/4`,
`message || "текст"`, `app/3` / `app/2`, один `@doc` / `@spec` на арность, `@ns` атрибутом,
helper'ы после `# ---`. Reference переведён: `Orders.Errors` и ещё три каталога с доменными
кодами (`Inventory.Item.Errors`, `Authz.Errors`, `ProjectIngest.Errors`) — reference остаётся
образцом нормы. `domain/3` по-прежнему зовёт сборка; пропущенный код — `FunctionClauseError`.
Проверки: `make`, `make reference-check`. Коммиты `b7a919f2`, `2adc8473`.
