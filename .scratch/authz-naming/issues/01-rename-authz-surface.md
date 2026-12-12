# 01: Имена порта доступа — `user_type`, `ns`, `extra_ns`, `check_access`

**What to build:** декларация порта `Project.Authz` и вся его поверхность переименованы по
ADR-0113: `account:` → `user_type:`, `namespace:` → `ns:`, `namespaces:` → `extra_ns:`,
`check_user/2,3` → `check_access/2,3`, `authz_namespaces/0` → `authz_ns/0`,
`Project.Authz.namespaces/0` → `Project.Authz.ns/0`, ключ конфигурации `namespaces:` → `ns:`.
Правила, `CONTEXT.md`, `CHANGELOG.md`, ADR и runnable reference обновлены.

**Status:** resolved

**Spec:** [Имена порта доступа: `user_type`, `ns`, `extra_ns`, `check_access`](../spec.md)

- [x] `docs/rules/app/10-architecture.md` — раздел «Проверка доступа», пример оглавления, пример
  порта, примеры usecase; `docs/rules/app/00-index.md` — текущая форма и строка «устаревшая форма →
  текущая».
- [x] `docs/rules/app/19-testing.md`, `docs/rules/app/23-personal-data.md` — мок и пример usecase;
  `docs/rules/12-errors.md` — `ns` ошибки против `ns` порта.
- [x] `CONTEXT.md` — статьи «Пользователь» и «Пространство разрешений».
- [x] `docs/adr/0113-authz-port-names.md`; шапки ADR-0042, 0046, 0054 — «Частично заменён
  ADR-0113».
- [x] `CHANGELOG.md` — «Ломающие изменения контракта», было → стало.
- [x] `reference/` — порт, заглушка, корень, оглавления контекстов, конфигурация, тест, приёмка,
  README.
- [x] `make rules-check`, `make reference-check` зелёные.
