# 03: Маркерные поколения и инвалидация фасада

**What to build:** фасад получает `invalidate/1` и `invalidate_all/0`, и чтение, начатое до инвалидации, больше не
оставляет устаревшего значения: значение в кеше несёт токены epoch и gen, а ответ сверяется с текущими маркерами.
ACL-скоуп входит в ключ через объявленную функцию, и `invalidate/1` делает недоступными все скоупы id.

**Blocked by:** 02 (фасад — чтение через кеш)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «Маркерные поколения», «Фасад `use Core.Cache.ReadRepo`»

- [x] Маркеры `{:epoch, Фасад}` и `{:gen, Фасад, id}` в том же Cachex, значение — `make_ref()`; создание — `get`, затем
      `put` свежего токена, если маркера нет (`put_new` и `get_and_update` не используются); значение —
      `{epoch, gen, value}`.
- [x] Fallback: epoch → gen → store; успех — `{:commit, {epoch, gen, value}, expire: ttl_ms}`, маркерам TTL продлевается
      до `2 × ttl_ms`.
- [x] Сверка маркеров на попадании и после промаха; несовпадение или отсутствие маркера — `del` ключа и один повтор
      `fetch`; второе несовпадение — прямое чтение store без записи, исход `:miss`.
- [x] `invalidate/1`: удалить `gen`, затем ключ без скоупа; `invalidate_all/0`: удалить `epoch`, затем `clear` (ошибка
      `clear` игнорируется). Оба — `Core.Result.unit()`; незапущенный кеш — `:ok`; прочий отказ или `exit` —
      `{:error, %Error{kind: :app, ns: :cache}}` с причиной в cause, коды — в каталоге `ns: :cache` по `12-errors.md`.
- [x] Опция `scope:` — литерал `{Модуль, :функция}` от `context` и `opts`; ключ `{Фасад, id, scope}`.
- [x] Тесты на публичном API фасада: гонка — дублёр store блокируется до сигнала теста, тест зовёт `invalidate/1`
      (и отдельно `invalidate_all/0`), отпускает store — следующее чтение отдаёт новое значение; повтор и прямой store
      после двух несовпадений; разные скоупы — разные значения, `invalidate/1` гасит все; маркер переживает
      повторную запись значения после истечения TTL; незапущенный кеш — `:ok`.
- [x] moduledoc фасада: поколения, гарантия и что скоупные значения физически доживают до TTL.
- [x] CHANGELOG: дополняется пункт «Новое» о фасаде из 02.
- [x] `make` зелёный.

## Comments

Реализовано на ветке `ticket/03-generations`.

Что изменилось:
- `Core.Cache.ReadRepo.Runtime`: маркерные поколения `{:epoch, Фасад}` / `{:gen, Фасад, id}` с токенами
  `make_ref()`; значение в кеше — `{epoch, gen, result}` (результат store целиком). Fallback читает/создаёт
  epoch, затем gen, затем store; маркерам продлевается TTL до `2 × ttl_ms`. Ответ сверяется с маркерами и на
  попадании, и после промаха; при несовпадении ключ удаляется и делается один повторный `fetch`, второе
  несовпадение читает store напрямую с исходом `:miss`. `invalidate/1` удаляет gen и ключ без скоупа;
  `invalidate_all/0` удаляет epoch и вызывает `clear`, ошибка `clear` игнорируется. Оба возвращают
  `Core.Result.unit()`, незапущенный кеш — `:ok`.
- `Core.Cache.ReadRepo.Cache`: `get/2`, `put/4`, `del/2`, `clear/1` рядом с `fetch/3` под
  `if Code.ensure_loaded?(Cachex)`.
- `use Core.Cache.ReadRepo`: опция-литерал `scope: {Модуль, :функция}`; scope вызывается с `(context, opts)`
  без `:store`, результат входит в ключ `{Фасад, id, scope}`. Сгенерированы `invalidate/1` и
  `invalidate_all/0`.
- Ошибки инвалидации: `%Error{kind: :app, ns: :cache}` с кодами `:invalidate_failed` /
  `:invalidate_all_failed`; причина — `parent` с `:cache_operation_failed` и исходным отказом в `detail`.
  Каталог `12-errors.md` дополнен.
- Тесты: `test/core/cache/read_repo_test.exs` — токены и TTL маркеров, гонки с `invalidate/1` и
  `invalidate_all/0` (store-дублёр блокируется до сигнала теста), прямое чтение после второго несовпадения,
  скоупы и их физическое выживание до TTL, маркер после истечения TTL значения, незапущенный кеш.
  `read_repo_compile_test.exs` — нелитеральный и неверный по форме `scope:`.
- Документы: moduledoc `Core.Cache.ReadRepo`, пункт «Новое» CHANGELOG (дополнен, не новый).

Отклонения и границы:
- Коды ошибок выбраны тикетом: `:invalidate_failed`, `:invalidate_all_failed`, `:cache_operation_failed`.
  Причина в `cause` — через `parent`, так как `%Error{}` принимает причиной только `%Error{}`.
- `scope:` проверяется на литерал и форму `{Модуль, :функция}`; наличие `fun/2` в модуле не проверяется на
  сборке, чтобы scope мог быть объявлен рядом с фасадом без compile-ребра.
- Событие `[:cache, :invalidation]` и счётчик инвалидаций не добавлялись — это тикет 04; успешная
  инвалидация логируется `debug`.
- Проверка: `DOCKER=true MIX_TEST_PARTITION=4 make` — зелёный (3863 passed, 10 excluded; boundary,
  rules, layout, spec, format, compile, compile-no-optional, consumer-check, xref, dialyzer, reference-check,
  credo, audit).
