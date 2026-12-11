# 08: Нормы кеша, ADR и миграция потребителей

**What to build:** разработчик приложения находит в своде `app/**` норму «используй фасад библиотеки» вместо «напиши
`.Cached` сам», а в CHANGELOG — пошаговую миграцию рукописного `.Cached`, инвалидатора и супервизора. Решения
подсистемы записаны в ADR. Тексты опираются на API, принятый приёмкой в reference.

**Blocked by:** 07 (приёмка кеша в reference)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Документы»

- [x] `app/16`: фасад библиотеки (MUST для нового кеша, SHOULD миграция рукописного при касании); набор событий из
      кодека вместо `<Aggregate>.Event.names()`; политика битого id с дефолтом полного сброса; ожидание проекции у
      read-модели на проекции; «`invalidate/1` делает скоупы недоступными»; таблица логов и метрик.
- [x] `app/17` — дерево кеша, Stream-only, курсор на экземпляр, тумблеры; `app/13` — раскладка `read_repo/` без
      `supervisor.ex`; `app/14` — набор событий инвалидатора; `app/19` — контрактный тест на `.Cached` остаётся нормой
      потребителя; `app/21` — событие инвалидации и счётчик; `app/10` — ключи кеша и прод-проверка тумблеров.
- [x] Свод библиотеки: `22-projections.md` — ссылка на ожидание проекции в инвалидаторе рядом с запретом кеша после
      `await`; `21-observability.md` — рекомендованный алерт, если он нужен.
- [x] ADR «Надёжный кеш read-модели»: маркерные поколения на токенах, `fetch` со сверкой, passthrough исключений,
      Stream-only и курсор на экземпляр, ожидание проекции, optional Cachex, конфиг через `Core.Config.cache!/1`;
      отступление доступа к app-env — в ADR-0006 или `DEBT.md`.
- [x] Решение через `domain-modeling`: нужны ли в `CONTEXT.md` термины «фасад кеша», «инвалидатор», «маркер поколения».
- [x] CHANGELOG, «Ломающие изменения контракта» или «Новое» — изменение нормы `app/16` с миграцией «было → стало»
      (`.Cached`, `.Invalidator`, `<ReadRepo>.Supervisor` → дерево библиотеки); тем же коммитом, что `app/**`
      (хук `changelog-lint`).
- [x] `make rules-check` и `make` зелёные; diff просмотрен на имена потребителей.


## Comments

- Нормы переписаны на фактический API `Core.Cache.*`: `use Core.Cache.ReadRepo`/`Core.Cache.Invalidator`,
  дерево `Core.Cache.ReadRepo.Supervisor`, `Core.Config.cache!/1`, события `[:cache, :request]` и
  `[:cache, :invalidation]`, исходы `invalidated`/`cleared`/`broken_id`. Примеры — из reference
  (`Index.ReadRepo.Cached`, `Index.ReadRepo.Invalidator`, `cache_test.exs`).
- `app/17`: рукописный `<ReadRepo>.Supervisor` заменён деревом библиотеки; добавлен раздел
  «Дерево кеша read-модели» (Stream-only, курсор `"<subscriber_name>.<instance>"`,
  `enabled:`/`invalidator.enabled:`), обновлены объявления контекста и `caches/0`.
- `app/13`: раскладка без `supervisor.ex`, `.Cached`/`.Invalidator` под `read_repo/`; Specs остаются
  только у `.Pg`.
- `app/14`: добавлен раздел «Набор событий инвалидатора» — набор из `types/0` и `upcasts:`,
  `{Кодек, :функция}` для сужения, строки тегов запрещены.
- `app/19`: добавлен раздел «Кеш» — контрактный тест `.Pg`/`.Cached` остаётся нормой потребителя,
  инвалидатор в тестах гоняется `Core.Outbox.Test.drain/2` через `topics/0`/`from_message/1`/`on_message/3`.
- `app/21`: добавлен счётчик `invalidations_total{cache,result}` и алерт `CacheBrokenInvalidationId`;
  в `21-observability.md` библиотеки — тот же алерт и пояснение, что выключенный инвалидатор не
  эмитит событие, а `:expired` фасад не эмитит.
- `app/10`: ключи кеша, optional Cachex и прод-проверка `CACHE_ENABLED`/`CACHE_INVALIDATOR_ENABLED`.
- ADR-0109 фиксирует поколения на токенах, `fetch` со сверкой, passthrough исключений, Stream-only и
  курсор на экземпляр, `await:` в инвалидаторе, optional Cachex и `Core.Config.cache!/1`; отступление
  доступа к app-env записано в `DEBT.md` (третье исключение).
- `CONTEXT.md`: по решению `domain-modeling` добавлены термины «Кеш read-модели» и «Инвалидатор
  кеша»; «маркер поколения» оставлен только в ADR/`@moduledoc` — это механизм, а не понятие домена.
- Проверки: `make rules-check` — 27 файлов, нарушений нет; полный `make DOCKER=true
  MIX_TEST_PARTITION=14` — `3924 passed, 10 excluded`, reference `50 passed`, `reference-check: ok`,
  credo/dialyzer/audit зелёные.
