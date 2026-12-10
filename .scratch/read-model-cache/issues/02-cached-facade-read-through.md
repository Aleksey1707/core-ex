# 02: Фасад кеша — чтение через кеш

**What to build:** разработчик объявляет `<ReadRepo>.Cached` строкой `use Core.Cache.ReadRepo, behaviour: <ReadRepo>`
и подменяет им `.Pg` в `config :project, <ReadRepo>, ...`. Фасад реализует тот же behaviour: `get/4` при
`version == :current` идёт через Cachex, остальное — в store из `config :project, <ReadRepo>.Cached, store:, ttl_ms:`.
Ошибки store не кешируются, исключение store долетает тем же исключением, недоступный кеш читается мимо кеша, исходы
уходят в `Core.Cache.Telemetry`. Инвалидации в этом тикете нет — её добавляет 03.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Зависимость и доступность», «Конфигурация», «Фасад
`use Core.Cache.ReadRepo`», «Исходы и исключения»

- [x] `{:cachex, "~> 4.1", optional: true}`; модули, зовущие Cachex, обёрнуты в `if Code.ensure_loaded?(Cachex)`;
      макрос на Cachex при компиляции не ссылается; `make compile-no-optional` зелёный.
- [x] `Core.Cache.ensure_available!/0` поверх `Core.Mq.Client.ensure_available!/1`: «нет в сборке» и «собрана без него».
- [x] `Core.Config.cache!/1` (аргумент — модуль фасада): app-env под `otp_app()`, `store:` — атом, `ttl_ms:` —
      положительное целое без дефолта, нарушение — `ArgumentError`; чтение в рантайме на каждом вызове; `make
      boundary-check` зелёный без исключений.
- [x] `use Core.Cache.ReadRepo`: опции-литералы `behaviour:`; `@behaviour <ReadRepo>`; по `behaviour_info(:callbacks)`
      сгенерированы все колбэки, последний `opts` с дефолтом `[]` (вызов `get/3` работает); behaviour без `get/4` или с
      `get_at` — `CompileError`.
- [x] Через кеш — только `get/4` при `:current` и `opts` из допустимого списка (`:store`, `:timeout`, `:log`,
      `:telemetry_options`); `%Version{}`, прочие `opts` и остальные методы — в store. `get!/4` — `Result.unwrap!` от
      `get/4` фасада. `opts[:store]` подменяет store и вырезается до делегирования.
- [x] Экспорт `cache/0` (атом процесса Cachex) и `cache_name/0` (`inspect(cache())`); ключ `{Фасад, id}`; значение
      кладётся с `expire: ttl_ms`.
- [x] Исходы: `:hit`, `:miss`; ошибка store — `{:ignore, {:error, _}}`, `:store_error`, вызывающий получает ту же ошибку;
      исключение, `throw`, `exit` из store — `catch` внутри fallback, `:store_error`, `:erlang.raise/3` снаружи, одно
      чтение store; отказ Cachex или `exit` вызова Courier — `:cache_error` и прямое чтение store.
- [x] Контекст OTel (через `Core.Otel`) и метаданные Logger восстанавливаются внутри fallback.
- [x] Тесты на публичном API фасада поверх фикстуры read-репозитория с управляемым дублёром store: перечисленные исходы
      и телеметрия, `not_found` не кешируется, обход кеша, `get/3`, `get!/4` совпадает со store, подмена `store:`,
      контекст OTel в fallback (`Core.OtelFixture`); `CompileError` — тестами компиляции; `Core.Config.cache!/1` — рядом с
      `Core.MacroConfigTest`.
- [x] moduledoc фасада (в том числе ожидание Courier без таймаута); `10-architecture.md` — Cachex среди optional и
      `Core.Config.cache!/1` в «Контракт конфигурации».
- [x] CHANGELOG: «Новое» — фасад; «Изменения контракта макросов» — optional Cachex и `Core.Cache.ensure_available!/0`.
- [x] `make` зелёный.


## Comments

Реализовано на ветке `ticket/02-cached-facade`.

Что изменилось:
- `{:cachex, "~> 4.1", optional: true}` в `mix.exs`/`mix.lock`; единственный модуль, зовущий Cachex, —
  `Core.Cache.ReadRepo.Cache` под `if Code.ensure_loaded?(Cachex)`. Макрос фасада на Cachex не ссылается.
- `Core.Cache.ensure_available!/0` поверх `Core.Mq.Client.ensure_available!/1` (`client: Cachex`,
  `adapter: Core.Cache.ReadRepo.Cache`, `dep: :cachex`, `requirement: "~> 4.1"`).
- `Core.Config.cache!/1`: app-env потребителя под `otp_app()` и модулем фасада, `store:` — модуль,
  `ttl_ms:` — положительное целое без дефолта; чтение в рантайме, `ArgumentError` на нарушение формы.
- `use Core.Cache.ReadRepo, behaviour:`: `@behaviour`, все колбэки по `behaviour_info(:callbacks)` с
  `opts \ []`, `get/4` — через кеш, `get!/4` — `Result.unwrap!` от `get/4` фасада, остальные — в store.
  `CompileError` на behaviour без `get/4` и на `get_at`/`get_many_at`.
- Read-through `Core.Cache.ReadRepo.Runtime`: ключ `{Фасад, id}`, `expire: ttl_ms`, исходы `:hit`/`:miss`,
  ошибка store (`:store_error`, ошибка не кешируется), исключение/`throw`/`exit` store ловятся в fallback,
  поднимаются снаружи `:erlang.raise/3` при одном чтении store, недоступный кеш — `:cache_error` и прямое
  чтение store. В fallback восстанавливаются OTel-контекст (`Core.Otel.with_ctx/2`) и `Logger.metadata/1`.
  `cache/0` и `cache_name/0`; `opts[:store]` подменяет store и вырезается.
- Тесты: `test/support/cache_read_repo_fixture.ex` (read-behaviour, управляемый store, `.Cached`),
  `test/core/cache/read_repo_test.exs`, `test/core/cache/read_repo_compile_test.exs`, `Core.Config.cache!/1`
  в `test/core/config_test.exs`.
- Документы: `docs/rules/10-architecture.md` (Cachex среди optional, `Core.Config.cache!/1` в контракте),
  `CHANGELOG.md` («Новое», «Изменения контракта макросов»).

Отклонения и границы:
- Инвалидации и маркерных поколений нет — их добавляет тикет 03; фасад оставляет `cache/0` как шов.
- Вызовы мимо кеша (`%Version{}`, посторонние `opts`) телеметрию не эмитят: обращения к кешу не было.
- Тест `Core.Config.cache!/1` лежит в `test/core/config_test.exs` (там уже есть уборка app-env), а не в
  `macro_config_test.exs`.
- Проверка: `DOCKER=true MIX_TEST_PARTITION=2 make` — зелёный (boundary/rules/layout/spec, format,
  compile, compile-no-optional, consumer-check, xref, dialyzer, 3847 тестов, reference-check, credo, audit).
