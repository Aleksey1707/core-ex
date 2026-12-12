# Имена порта доступа: `user_type`, `ns`, `extra_ns`, `check_access`

Type: spec
Status: done

## Problem Statement

Декларация `use Project.Authz` называет `account:`, `namespace:` и `namespaces:`: `account` не
говорит, что в значении тип, пара `namespace`/`namespaces` не различает пространство модуля и
дополнительные, а `check_user` и `account:` называют одно разными словами. Английское имя не
совпадает с русским термином свода, а `CONTEXT.md` не держит статей «Пользователь» и «Учётная
запись» — различие между этими словами не зафиксировано.

## Decisions

- `account:` → `user_type:` (атом или список типов, как раньше); `namespace:` → `ns:`;
  `namespaces:` → `extra_ns:`; `check_user/2,3` → `check_access/2,3`.
- `authz_namespaces/0` → `authz_ns/0` (оглавление и корень), `Project.Authz.namespaces/0` →
  `Project.Authz.ns/0`, ключ конфигурации `namespaces:` → `ns:`.
- `ns` — сокращение от namespace; смысл задаёт место использования: `Authz.ns/0` — реестр
  пространств, `Authz.Errors.ns/0` — категория ошибок.
- «Пользователь» — идентичность вызывающего, не обязательно человек; `user_type: :system` —
  законное значение; в тексте свода то же, что «учётная запись».
- Проза порта: «тип учётной записи» → «тип пользователя» там, где называется значение опции и
  первый аргумент `check/4`; остальные «учётная запись» (системная запись, 401, блокировка,
  аксессор) не меняются.
- `CONTEXT.md` — статьи «Пользователь» и «Пространство разрешений»; ADR-0113 частично заменяет
  ADR-0042/0046/0054 в части имён; `CHANGELOG.md` — «Ломающие изменения контракта», было → стало;
  `docs/rules/app/00-index.md` — текущая строка порта и строка «устаревшая форма → текущая».
- Не меняются: `check/4`, `declared!/3`, `registry!/1`, `validate!/0`, `Project.Authz` /
  `.Stub` / `.Errors`, коды `:access_denied` / `:unauthorized`, мок `ProjectTest.Authz`.

## Verification

`make rules-check`, `make reference-check`.
