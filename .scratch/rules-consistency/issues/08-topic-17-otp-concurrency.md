# 08: Тема 17 — OTP и конкурентность

**What to build:** Нормы дерева процессов, `init/1` против `handle_continue`, backoff, таймаутов,
mailbox, имён процессов, `trap_exit` и graceful shutdown сверены с кодом, ADR-0045, ADR-0050 и
соседними темами; протухшие факты и коллизии устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Названные модули, колбэки, опции и порядок детей совпадают с кодом и app/17 (08-04, 08-07,
  08-08, 08-09; остальное сверено без расхождений).
- [x] Нормы backoff, `init/1`, таймаутов `GenServer.call` и mailbox не противоречат темам 14 и 21
  (08-02, 08-11).
- [x] Упоминание `Core.Workers.PromEx` и `watch_list` сверено с кодом и `DEBT.md` (08-01, 08-13).
- [x] Интервал следующего тика и тест без процесса описаны одинаково в обоих ярусах (08-03, 08-10).
- [x] Находки — в `## Findings`; спорного нет; правка app-яруса — в `## CHANGELOG`.
- [x] `make rules-check` зелёный (26 файлов, нарушений нет).

## Findings

Строки — на момент находки, до правки.

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 08-01 | `docs/rules/17-otp-concurrency.md:31-34` | протухший факт: «`Core.Workers.PromEx` поле `required:` не читает» ссылается на поле watch-элемента, которого нет ни в плагине, ни в текущем контракте `watch_list`; плагин не различает обязательные элементы. Формулировка заменена, запись `DEBT.md` не нужна | низкая | починено |
| 08-02 | `docs/rules/17-otp-concurrency.md:56-58` | коллизия норм: список допустимых операций `init/1` не включал `Process.flag(:trap_exit, true)`, хотя его ставят в `init/1` все процессы с единицей работы в колбэке (`Stream.Reader`/`Writer`, `Outbox.Poller`, `MqSubscriberReliable`, `Projection.Reader`, `Aggregate.Process.Server`) | средняя | починено |
| 08-03 | `docs/rules/17-otp-concurrency.md:206` | протухший факт: пример `Reader.next_tick(backoff, :idle, false)` ожидал изменение только `idle_ms`; `next_tick/3` сбрасывает ещё и `retry_ms` в `retry_min_ms` (`lib/core/es/projection/reader.ex:368-369`) | низкая | починено |
| 08-04 | `docs/rules/app/17-otp-concurrency.md:379` | коллизия норм: пример `contexts/0` перечислял `Billing` перед `Orders`, хотя `Billing` реагирует на события `Orders` (там же, «Место компонента») и по норме идёт после зависимости | средняя | починено |
| 08-05 | `docs/rules/app/17-otp-concurrency.md:386` | дубль нормы: строки лога «запущено» / «отключено» / «пропущено: нет зависимости» разошлись с main 17 и кодом («запущен» / «отключён» / «пропущен») | низкая | починено |
| 08-06 | `docs/rules/app/17-otp-concurrency.md:394-396` | коллизия норм: tunables кеша отнесены к `config/runtime.exs`, тогда как TTL кеша — compile-time `config.exs` (`16-caching.md`, «Конфигурация»; `10-architecture.md:405`) | средняя | починено |
| 08-07 | `docs/rules/app/17-otp-concurrency.md:512-514` | протухший факт: сводка порядка детей outbox («writer'ы, поллеры и cleaner») не отражает построение «соединение (если задано) → writer (если задан) и поллер каждого элемента → cleaner» (`lib/core/outbox/supervisor.ex:322-327`) | низкая | починено |
| 08-08 | `docs/rules/app/17-otp-concurrency.md:514` | битая ссылка: `docs/adr/0045-outbox-ready-tree.md` в app-ярусе не разрешается у потребителя; нужен путь `deps/core/docs/adr/…` (`app/00-index.md`, «Адресация ссылок») | низкая | починено |
| 08-09 | `docs/rules/app/17-otp-concurrency.md:603-604` | протухший факт: `cache/0` фасада не объявлен ни в `16-caching.md`, ни в коде; пример владельца имени обобщён | низкая | починено |
| 08-10 | `docs/rules/app/17-otp-concurrency.md:655-656` | коллизия норм: тест цикла описан только через `run_once/1`; добавлено указание на main-норму расчёта следующего тика таблицей `next_tick/3` | низкая | починено |
| 08-11 | `docs/rules/17-otp-concurrency.md:171-208`, `docs/rules/app/17-otp-concurrency.md:645-661` | сверка: backoff, `init/1`, таймауты `GenServer.call` и mailbox совпадают с 14 («Poller scheduling», «Единственность поллера») и 21 (`WorkerMailboxHigh`, `WorkerDown`); формулы `Cleaner` / `Poller` — с кодом | — | не дефект |
| 08-12 | `docs/rules/DEBT.md:100-110` | правило ↔ DEBT: запись «Реактор дублёра доставки без backoff» актуальна — `Core.Outbox.Test.Reactor` по-прежнему опрашивает раз в 10 мс, условие снятия не выполнено | — | не дефект |
| 08-13 | `docs/rules/17-otp-concurrency.md:31-34` | правило ↔ DEBT: `Core.Workers.PromEx` не читает `required:` и не различает элементы, `watch_list/1` деревьев при выключенном поддереве отдаёт `[]`; отдельной записи `DEBT.md` нет и не требуется | — | не дефект |

## CHANGELOG

Правка app-яруса (`docs/rules/app/17-otp-concurrency.md`) — пункт в «Не выпущено», раздел «Новое»:

```markdown
- **Уточнения в `app/17-otp-concurrency.md`.** Пример `contexts/0` ставит `Orders` перед
  `Billing` (Billing реагирует на события Orders); порядок детей очереди outbox назван по
  построению дерева (соединение → writer и поллер каждого элемента → cleaner); ссылка ADR-0045
  записана путём `deps/core/docs/adr/…`; строки тумблера — «запущен» / «отключён» / «пропущен»;
  убрано упоминание `cache/0`; tunables кеша не отнесены к `runtime.exs` (TTL — compile-time
  `config.exs`, `16-caching.md`). Правка кода потребителя не требуется.
```

## Answer

Тема 17 сверена в обоих ярусах с кодом, ADR-0045, ADR-0050 и темами 13, 14, 16, 21.

- **Дерево процессов.** `Core.Es.Projection.Supervisor` — `rest_for_one`: `Registry` → читатели →
  слушатели; `Core.Outbox.Supervisor` — `rest_for_one`: соединение (если задано) → writer (если
  задан) и поллер каждого элемента `pollers:` → `Cleaner`; `MqSubscriberReliable.Supervisor` —
  DLQ-writer → reader и подписчик на каждый топик; `<Aggregate>.Process` — `Registry` →
  `DynamicSupervisor` под `rest_for_one`. Тумблеры `enabled:` возвращают `:ignore` с `info`
  «отключён», `projections: []` / `topics: []` — «пропущен: нет …»; `enabled: true` при
  `pollers: []` — `ArgumentError` (ADR-0045, ADR-0050). App/17 приведён к этому построению.
- **`init/1` и `handle_continue/2`.** Сетевых вызовов и запросов в БД в `init/1` нет; подписка
  `Stream.Reader` идёт в `handle_continue/2` с backoff `retry_min_ms` … `retry_max_ms`, сбой
  приходит как `exit` и ловится. В список допустимых операций `init/1` добавлен
  `Process.flag(:trap_exit, true)`: его ставят все процессы с единицей работы в колбэке.
- **Backoff, call и mailbox.** `Cleaner` — `retry_min_ms` ×2 до `interval_ms`, `Poller` —
  `idle_min_ms` ×2 до `poll_interval_ms`, сброс по успеху; `:retry` поллера уходит в backoff и при
  пришедшем `:wake`. `next_tick/3` — чистая функция с табличным тестом без процесса; пример
  исправлен (сброс `retry_ms`). `GenServer.call` — явный таймаут, `:infinity` только при внешнем
  ограничении; mailbox схлопывает `:wake` (`flush_wakes/0`), алерт `WorkerMailboxHigh` — 21.
- **Имена, `trap_exit`, shutdown.** Статические синглтоны — `name: __MODULE__`/атом опций;
  получатели сигналов — `Registry` `keys: :duplicate`, ожидающий `await/3` — alias и снятие
  записи в `after`; `trap_exit` у владельцев внешнего ресурса и у единицы работы в одном
  колбэке; `:shutdown` с запасом на работу.
- **`Core.Workers.PromEx` и `DEBT.md`.** Плагин не читает `required:` и не различает элементы:
  отсутствующий процесс даёт `up=0`; поэтому `watch_list` поддерева фильтруется его тумблером и
  отдаёт `[]`. Запись DEBT о тестовом реакторе без backoff верна и сроку снятия не соответствует.
- **app/17.** Исправлены порядок `contexts/0`, строки лога, TTL кеша, порядок и адрес ADR-0045,
  `cache/0`, указание на таблицу `next_tick/3`.

Проверки: `make rules-check` — 26 файлов, нарушений нет. Код библиотеки, `CHANGELOG.md` и чужие
файлы свода не менялись.
