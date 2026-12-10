# 02: Фасад кеша — чтение через кеш

**What to build:** разработчик объявляет `<ReadRepo>.Cached` строкой `use Core.Cache.ReadRepo, behaviour: <ReadRepo>`
и подменяет им `.Pg` в `config :project, <ReadRepo>, ...`. Фасад реализует тот же behaviour: `get/4` при
`version == :current` идёт через Cachex, остальное — в store из `config :project, <ReadRepo>.Cached, store:, ttl_ms:`.
Ошибки store не кешируются, исключение store долетает тем же исключением, недоступный кеш читается мимо кеша, исходы
уходят в `Core.Cache.Telemetry`. Инвалидации в этом тикете нет — её добавляет 03.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Зависимость и доступность», «Конфигурация», «Фасад
`use Core.Cache.ReadRepo`», «Исходы и исключения»

- [ ] `{:cachex, "~> 4.1", optional: true}`; модули, зовущие Cachex, обёрнуты в `if Code.ensure_loaded?(Cachex)`;
      макрос на Cachex при компиляции не ссылается; `make compile-no-optional` зелёный.
- [ ] `Core.Cache.ensure_available!/0` поверх `Core.Mq.Client.ensure_available!/1`: «нет в сборке» и «собрана без него».
- [ ] `Core.Config.cache!/1` (аргумент — модуль фасада): app-env под `otp_app()`, `store:` — атом, `ttl_ms:` —
      положительное целое без дефолта, нарушение — `ArgumentError`; чтение в рантайме на каждом вызове; `make
      boundary-check` зелёный без исключений.
- [ ] `use Core.Cache.ReadRepo`: опции-литералы `behaviour:`; `@behaviour <ReadRepo>`; по `behaviour_info(:callbacks)`
      сгенерированы все колбэки, последний `opts` с дефолтом `[]` (вызов `get/3` работает); behaviour без `get/4` или с
      `get_at` — `CompileError`.
- [ ] Через кеш — только `get/4` при `:current` и `opts` из допустимого списка (`:store`, `:timeout`, `:log`,
      `:telemetry_options`); `%Version{}`, прочие `opts` и остальные методы — в store. `get!/4` — `Result.unwrap!` от
      `get/4` фасада. `opts[:store]` подменяет store и вырезается до делегирования.
- [ ] Экспорт `cache/0` (атом процесса Cachex) и `cache_name/0` (`inspect(cache())`); ключ `{Фасад, id}`; значение
      кладётся с `expire: ttl_ms`.
- [ ] Исходы: `:hit`, `:miss`; ошибка store — `{:ignore, {:error, _}}`, `:store_error`, вызывающий получает ту же ошибку;
      исключение, `throw`, `exit` из store — `catch` внутри fallback, `:store_error`, `:erlang.raise/3` снаружи, одно
      чтение store; отказ Cachex или `exit` вызова Courier — `:cache_error` и прямое чтение store.
- [ ] Контекст OTel (через `Core.Otel`) и метаданные Logger восстанавливаются внутри fallback.
- [ ] Тесты на публичном API фасада поверх фикстуры read-репозитория с управляемым дублёром store: перечисленные исходы
      и телеметрия, `not_found` не кешируется, обход кеша, `get/3`, `get!/4` совпадает со store, подмена `store:`,
      контекст OTel в fallback (`Core.OtelFixture`); `CompileError` — тестами компиляции; `Core.Config.cache!/1` — рядом с
      `Core.MacroConfigTest`.
- [ ] moduledoc фасада (в том числе ожидание Courier без таймаута); `10-architecture.md` — Cachex среди optional и
      `Core.Config.cache!/1` в «Контракт конфигурации».
- [ ] CHANGELOG: «Новое» — фасад; «Изменения контракта макросов» — optional Cachex и `Core.Cache.ensure_available!/0`.
- [ ] `make` зелёный.
