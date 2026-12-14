# 02: `StartLinkOpts` — опции процесса без схемы

**What to build:** новая Credo-проверка закрывает дыру `OptsSchema`: `def start_link(opts)`,
передающий опции в `GenServer.start_link/3` для чтения в `init/1`, теперь трактуется как опции
процесса и требует `@opts_schema` над точкой входа. Ложные срабатывания исключены.

**Blocked by:** 01 — `OptsSchema`: `ignore:` и устаревшие записи

**Status:** resolved

- [x] `CredoChecks.StartLinkOpts` срабатывает на `def start_link(opts)` с переменной `opts` в голове
      и без `@opts_schema`, в том числе при передаче опций в `GenServer.start_link/3`.
- [x] Не срабатывает: схема стоит через `@doc`/`@spec`/`@impl` между атрибутом и `def`;
      `defdelegate`; пасстhrough `Supervisor.start_link(children, opts)`; определение внутри
      `quote`; `def start_link([])`.
- [x] Проверка поддерживает общий параметр `ignore:` с устаревшими записями (от общих тикетов 01).
- [x] Тесты в `test/scripts/credo_checks_test.exs`: одно срабатывание и каждое исключение.
- [x] `make credo` зелёный; над `lib/` библиотеки ноль срабатываний.
