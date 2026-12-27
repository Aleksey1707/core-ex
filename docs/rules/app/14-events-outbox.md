# События и outbox приложения

- **Область.** `lib/project/domain/**/{event,outbox}*`, `lib/project_app/application.ex` (опции
  очереди), подписчики брокера и фоновые задачи, ключи `OUTBOX_*` в `config/runtime.exs`.
- **Читать перед.** Новым событием или правкой его wire-формата, правкой outbox и подписчиков,
  разбором записей `:failed` и сообщений в DLQ.
- **Словарь.** Плейсхолдеры и модальность — `deps/core/docs/rules/00-index.md`.

Контракты `Es.Event`, `Es.Event.Codec`, `Es.Outbox`, lifecycle записи (`:new` → `:in_work` →
`:published` / `:failed`), аренду поллера, delivery, DLQ и правила совместимости событий
нормирует `deps/core/docs/rules/14-events-outbox.md`. Здесь — как это заводится в приложении.
Раскладка — по файлу на событие (`13-repos.md`, «Событие и команда»).

## Хранилище событий

Таблиц `<aggregate>_events`, модулей `<Aggregate>.Event.Repo` и своих миграций под них у
приложения нет; одно хранилище `es_events` на приложение, запрет прямого
`Core.Es.Store.append/5` и порядок событий по позиции — `deps/core/docs/rules/13-repos.md`,
«Хранилище событий (`Core.Es.Store`)».

## Wire-тег события

- Единственный источник тега — `tags:` кодека событий агрегата (`@tag_by_mod` в примерах
  `<Aggregate>.Event.Codec`); `Event.name/1` и `names/0` берут его оттуда, локальных списков
  строк в подписчиках и инвалидаторах MUST NOT.
- Тег MUST быть квалифицирован типом агрегата (`order.created`, а не `created`) и уникален
  **на всё приложение**: кодек держит уникальность только внутри себя, а в брокере, в хранилище
  событий и в странице потока на границе тег лежит рядом с чужими. Префикс — `type:` кодека,
  тип агрегата в snake_case.
- Уникальность внутри кодека держит `CompileError` библиотеки, квалификацию префиксом и
  уникальность между агрегатами — ратчет приложения (`19-testing.md`, «Ратчеты»).
- Запись outbox, которую собирает не маппинг события, а usecase (внешний контракт потребителя),
  под правило квалификации не подпадает: это не событие агрегата. Такая запись MUST иметь
  собственное имя и документированную нагрузку.

Проверяется: `use Core.Es.Event.TagsCase` — тест-модуль приложения на все свои кодеки
(`deps/core/docs/rules/19-testing.md`, «Wire-теги событий»).

## Набор событий инвалидатора

Инвалидатор кеша не держит свой список тегов: набор топика выводит библиотека из кодека
семейства — `types/0` плюс ключи `__es_upcasts__/0`, — и новое событие агрегата начинает
инвалидировать кеш без правки инвалидатора (`16-caching.md`, «Инвалидатор»).

```elixir
# хорошо — набор из кодека семейства; старые теги апкастов входят в него
use Core.Cache.Invalidator,
  cache: Project.Domain.<BC>.<ReadModel>.ReadRepo.Cached,
  topics: [{Project.Domain.<BC>.<Aggregate>.Outbox, policy: :id, await: <ReadModel>.Projection}]

# плохо — локальный список имён: расходится с кодеком и теряет старые теги
topics: [{"<aggregate>", policy: :id, events: ["<aggregate>.created"]}]
```

- Строки тегов в `events:` MUST NOT: `events:` — `:all` (по умолчанию у топика-модуля) или
  `{Кодек, :функция}` с подмножеством wire-тегов. Подмножество вне кодека — `CompileError`, поэтому
  опечатка не собирается.
- Переопубликованные записи `Core.Outbox.Release.republish_since/2` несут старые теги из
  `upcasts:`; набор без них молча пропустил бы инвалидацию.
- Топик своего приложения берётся модулем `<Aggregate>.Outbox`, а не литералом; у строкового
  топика `events:` обязательна и задаётся кодеком или `{Кодек, :функция}`.
- Событие другого агрегата в топике не гасит чужой ключ: `policy: :id` разбирает id кодеком
  семейства, а для произвольного множества ключей объявляется `policy: :all` (`16-caching.md`).

## Совместимость

Строки в хранилище событий живут вечно и читаются текущим кодом; несовместимое изменение
обнаружится не в тесте, а на проде — при чтении истории.

Версия схемы события — **его тег**: несовместимая правка нагрузки — это новый тег плюс апкаст со
старого, а не правка старого. Таблица допустимого (удаление тега, переписывание записанных
строк, ужесточение проверок Prim) и механика цепочки апкастов —
`deps/core/docs/rules/14-events-outbox.md`, «Совместимость событий».

- Каждый агрегат с событиями MUST иметь golden-фикстуры и тест совместимости (`19-testing.md`);
  как фикстуры ведутся — `deps/core/docs/rules/14-events-outbox.md`, «Golden-фикстуры».
- Страница потока MUST быть safe: событие с типом, который кодек больше не знает, даёт доменную
  ошибку, а не роняет процесс.
- До первого релиза приложения несовместимая правка идёт на месте, без нового тега и апкаста;
  golden-фикстуры и тест совместимости остаются (`00-index.md`, «Первый релиз»).

## Топики и запись в очередь

- Маппинг события в запись очереди — `<Aggregate>.Outbox` (`use Es.Outbox`); топик
  валидируется на компиляции.
- Имя топика — множественное число, одно написание на всё приложение, объявляется один раз в
  `<Aggregate>.Outbox`.
- Запись, которую собирает usecase, несёт заголовки от него самого: имя, идентификатор агрегата
  и доменные ключи, по которым фильтрует потребитель. Delivery их не достраивает, заголовки
  событий агрегата ставит `from_event/1` — `deps/core/docs/rules/14-events-outbox.md`,
  «Aggregate → Outbox.Record».
- Такая запись — интеграционное событие: библиотека её не шифрует, и ПДн в ней — передача третьему
  лицу (`23-personal-data.md`, «Интеграция»).
- Накопленные в агрегате события сбрасываются в хранилище и очередь **в той же транзакции**,
  что и запись агрегата; публикация в брокер идёт после commit, из поллера
  (`deps/core/docs/rules/13-repos.md`; публикация — `deps/core/docs/rules/14-events-outbox.md`,
  «Outbox lifecycle»).
- Подписчик на топик своего приложения MUST брать его у производителя —
  `<Aggregate>.Outbox.topic/0`, литерал топика у подписчика MUST NOT: топик — часть контракта
  событий производителя, и переименованный в `use Es.Outbox` топик оставил бы подписчика читать
  старый. Поэтому модуль outbox — публичная роль контекста-производителя рядом с семейством
  событий (`10-architecture.md`, «Публичность модулей и границы контекстов»).
- Топик в паттерне головы функции подписчика или в опции его макроса MAY браться атрибутом модуля
  `@topic Order.Outbox.topic()`: значение вычисляется на компиляции, и сборка пересобирает
  подписчика при смене топика производителя — compile-зависимость от модуля outbox и есть та связь,
  которую держит правило выше.

  ```elixir
  # хорошо — топик в голове функции подписчика: атрибут от производителя, а не литерал;
  # topic сообщения — Prim `Core.Mq.Topic`, сравнивается его строка
  @topic Project.Domain.Orders.Order.Outbox.topic()

  def on_message(%Core.Mq.Message{topic: topic} = message, context),
    do: rule(Core.Mq.Topic.value(topic), message, context)

  defp rule(@topic, message, context), do: ...
  ```

```elixir
# плохо — литерал топика производителя: подписчик не узнает о его переименовании
topics: [
  [
    reader: {Core.Mq.Stream.Reader, topic: Core.Mq.Topic.new!("orders"), …},
    subscriber: [topic: "orders", …]
  ]
]

# хорошо — топик из модуля outbox производителя, экспорт его контекста
alias Project.Domain.Orders.Order

topics: [
  [
    reader: {Core.Mq.Stream.Reader, topic: Core.Mq.Topic.new!(Order.Outbox.topic()), …},
    subscriber: [topic: Order.Outbox.topic(), …]
  ]
]
```

## Единственность поллера

Порядок доставки держится на том, что на топик-группу работает ровно **один** поллер: очередь
читается по времени создания, публикация идёт последовательно в одном процессе.
`FOR UPDATE SKIP LOCKED` защищает от дублей, но не от перестановки сообщений между нодами.

- `OUTBOX_ENABLED=true` MUST стоять ровно на одном инстансе.
- Обе проверки старта делает дерево `Core.Outbox.Supervisor` до подъёма своих детей: включённая
  очередь вместе с заданной кластеризацией (`DNS_CLUSTER_QUERY` → `cluster_query:`) и
  пересекающиеся фильтры топиков поллеров роняют старт `ArgumentError` с инструкцией
  (`deps/core/docs/rules/14-events-outbox.md`, «Единственность поллера»). Своих копий проверок у
  приложения нет: свой корень очереди — MUST NOT (`17-otp-concurrency.md`, «Готовое дерево без
  корня»).
- Осознанный отказ от гарантии порядка включается **явным** тумблером
  (`OUTBOX_ALLOW_CLUSTER=true` → `allow_cluster: true`): старт разрешён, `warning` пишет само
  дерево. Ставить тумблер там, где порядок важен, — MUST NOT.
- Concurrency поллера больше единицы — MUST NOT.
- Несколько поллеров MAY существовать, если они разделены по топикам: фильтры элементов
  `pollers:` MUST NOT пересекаться. Полнота разбиения на старте не проверяется: набор топиков в
  рантайме недоказуем (`Core.PubSub.OutboxPublisher`). Топик вне фильтров — ошибка конфигурации,
  её ловит алерт `OutboxOldestNewHigh` (ADR-0093).
- Несколько нод без потери порядка требуют лидер-элекции (`:global` / advisory-lock на
  топик-группу); библиотека её не даёт.

### Ручной failover поллера

Перенос без встроенной лидер-элекции — ручная операция: на топик-группу в каждый момент
работает один поллер. Reference исполняет те же шаги сценарием (`reference/check.exs`,
фаза «failover outbox: перенос активного поллера»; замер и условия — `reference/README.md`).

1. Остановить старый инстанс или его дерево `Core.Outbox.Supervisor`; `OUTBOX_ENABLED=true`
   на нём MUST быть снят: два дерева на двух инстансах порядок не сохранят.
2. На новом инстансе выставить `OUTBOX_ENABLED=true` и поднять приложение. Поллер сам
   подхватит и `:new`, и `:in_work` с истёкшей арендой (`OUTBOX_LOCK_DURATION`); порядок —
   `order_by: [created_at, id]` (`deps/core/docs/rules/14-events-outbox.md`, «Порядок доставки»).
3. `requeue` MUST NOT вызываться: записи не `:failed`, а `mix outbox.requeue` сбросил бы
   `attempts` и окно `OUTBOX_MAX_ATTEMPTS` (`Runbook: записи в :failed`).
4. Проверить `queue_counts/0` (`:failed == 0`), `oldest_age_seconds(:new)` (убывает), порядок
   доставленных записей по `created_at, id` без пропусков и единственность дерева:
   `Process.whereis(Core.Outbox.Supervisor)` один, второй `start_link` даёт
   `{:error, {:already_started, _}}`.
5. Замерить RTO — время от остановки старого владельца до первой публикации нового — и
   записать его вместе с условиями: `OUTBOX_LOCK_DURATION`, `OUTBOX_IDLE_MIN`,
   `OUTBOX_POLL_INTERVAL`, `OUTBOX_BATCH_SIZE`, размер очереди.

Reference измерил ручной перенос по этим шагам: **RTO = 14–15 мс** (15, 15, 14 на трёх
прогонах подряд) при 6 записях, `batch_size: 2`, `idle_min_ms: 10`, `poll_interval_ms: 50`,
`lock_duration_seconds: 1`, на локальной `project_reference_check` (Postgres из
`deploy/infra`). Условия сценария и замер — `reference/README.md`, «Failover outbox». Значение —
факт этого сценария, а не универсальный порог: порог RTO принадлежит приложению.

Если измеренный RTO неприемлем или после переключения нарушен порядок, ручной перенос MUST NOT
считаться достаточным: нужно отдельное решение о lease/leader election с fencing и анализом
порядка при переключении; в библиотеке его нет.

## Подписчики

- Место подписчика: топика своего приложения — реакция в реагирующем контексте, топика внешней
  системы вместе с разбором её формата и DLQ — вход `ProjectIngest`
  (`17-otp-concurrency.md`, «Место компонента»); `repo:` его деревьев — `10-architecture.md`,
  «Публичность модулей и границы контекстов».
- Исход обработки сообщения MUST быть явным: `:ok`, `{:skip, reason}`, `{:reject, error}` или
  `{:error, _}`.
- Событие, на которое у подписчика нет правила, — `{:skip, :irrelevant_event}` **без** лога:
  в топике идут все события агрегата, и каждый чужой тег превращался бы в строку в проде.
- Неразбираемое тело и запись, нарушающая инвариант, — повтор не поможет. У подписчика с
  `dlq_writer` — `{:reject, error}` из `from_message` или `on_message`: сообщение сразу уходит в
  DLQ и сохраняется для разбора. Без `dlq_writer` отказ повторяется бесконечно, поэтому там —
  `{:skip, :unprocessable}` с `warning`. `{:error, _}` остаётся только для сбоев, которые retry
  может починить.
- Подписчику, которому хватает заголовков, тело разбирать MUST NOT. Решение по заголовкам,
  ключу или топику SHOULD стоять в `filter:` подписчика, а не в `on_message`: отвергнутое
  фильтром коммитится до `from_message`, и тело не декодируется вовсе.
- Подписчик — инфраструктурный адаптер: разбирает сообщение, отображает «тег события → вызов
  usecase» реагирующего контекста и возвращает исход. Доменных правил, прямых `Repo`/`ReadRepo`/
  `DAO` и записи состояния в обход usecase в нём нет; отображение реакции — прикладное, не
  доменное решение агрегата (`10-architecture.md`, «Роли внутри контекста»).
- Сообщение о событии агрегата своего приложения `from_message` разбирает
  `Core.Es.Event.Message.load/2`: она расшифровывает ПДн-значения и отдаёт исходы в форме
  `from_message` (`deps/core/docs/rules/23-personal-data.md`, «Подписчик того же приложения»).
  Уничтоженное значение, перекладывание ПДн в свой агрегат и другое приложение на `:core` —
  `23-personal-data.md`, «Интеграция».
- Имя подписчика MUST быть своё у каждого компонента: разные компоненты читают пересекающиеся
  топики со своим offset.
- DLQ-writer компонента MUST быть свой, а не общий с outbox: тот выключается вместе с
  очередью, а выход для «ядовитого» сообщения обязан работать независимо. У DLQ-writer'а на
  `Core.Mq.Stream.Writer` `reference_prefix` MUST быть отдельный — общий с outbox пересёк бы
  счётчики подтверждений по одноимённым топикам. Место writer'а в дереве компонента —
  `17-otp-concurrency.md`, «Дерево процессов».
- Правило, читающее read-модель event-sourced агрегата, MUST дождаться проекции по потоку
  **того агрегата, чью read-модель читает** (`deps/core/docs/rules/22-projections.md`). Read-модель
  другого контекста правило читает его экспортированный `ReadRepo` с `wait:`, а ошибка ожидания —
  `{:error, _}`, повтор сообщения (`10-architecture.md`, «Usecases»). Состояние агрегата без
  отставания — экспортированный `ReadRepo` read-модели без таблицы (`13-repos.md`, «Read-модель»).

### Чтение топика Kafka

Топик Kafka читается `Core.Mq.Kafka.Reader` под `Core.PubSub.MqSubscriberReliable` — без
consumer group, со смещениями и арендой топика в БД приложения
(`deps/core/docs/adr/0033-kafka-reader-without-consumer-group.md`).

- Миграция таблиц читателя MUST делегировать `Core.Mq.Kafka.Migration` (README библиотеки,
  «Миграции»). Строки `mq_kafka_offsets` вручную MUST NOT удаляться: без строки партиция
  читается со стартовой позиции — по умолчанию с начала топика.
- `from_message` MUST разбирать tombstone: `body: nil` — удаление ключа в компактном топике, а
  не ошибка разбора.
- Ключ чужого топика — байты: `Core.Mq.Key.value/1` MUST NOT уходить в лог или JSON как строка без
  проверки UTF-8.
- Читателю одного топика с другим `subscriber_name` MUST быть свой клиент `:brod`: консьюмер
  партиции принимает одного подписчика.
- `dlq_writer` на RabbitMQ Stream у подписчика на Kafka SHOULD NOT: конверт стрима не выражает
  tombstone и байтовый ключ, выброс такого сообщения отказывает, и оно остаётся без commit. DLQ
  такого подписчика — Postgres («DLQ в Postgres»).
- Приложение с читателем Kafka SHOULD подключать `kafka_readers:` плагина `Core.Mq.PromEx` и
  алерты `MqKafka*` (`deps/core/docs/rules/21-observability.md`, «Отставание чтения Kafka»):
  смещения в своей таблице не видны мониторингу групп брокера, и отставание видно только по ним.

### DLQ в Postgres

Подписчик на топик, которым приложение не владеет, выбрасывает отклонённое в таблицу `mq_dlq`
своей БД: `Core.Mq.Dlq.Writer` в `dlq_writer:` дерева, перечитывание — `Core.Mq.Dlq.Reader` под
подписчиком с тем же обработчиком (`deps/core/docs/rules/14-events-outbox.md`, «Идемпотентность
потребителей»).

- Миграция таблицы MUST делегировать `Core.Mq.Dlq.Migration` (README библиотеки, «Миграции»).
- `subscriber_name:` DLQ-writer'а MUST быть свой у каждого компонента, как имя подписчика: по нему
  читатель перечитывания отличает записи компонента от чужих записей того же топика.
- Перечитывание — отдельное дерево `Core.PubSub.MqSubscriberReliable.Supervisor` компонента:
  топик в дереве не повторяется, а читатель перечитывания стоит на том же топике, что исходный.
  У дерева свой `Core.Mq.Dlq.Writer` с тем же `repo:` и `subscriber_name:`, но своим `name:` —
  повторный отказ перечитанного вернётся в ту же таблицу. `poll_interval_ms:` подписчика
  перечитывания SHOULD NOT задаваться меньше секунды: пустой `get` — запрос в базу. Без опции
  подписчик опрашивает `Core.Mq.Dlq.Reader` раз в 5 с — умолчание объявляет сам читатель.
- Задача релиза для оператора MUST звать `Core.Mq.Dlq.Release.requeue/2` после
  `Application.load(:project)`, а не собственный `UPDATE`: статус и захват записи — контракт
  библиотеки.
- Строки `dead` вручную MUST NOT удаляться: строка — единственный след сообщения. Строки
  `processed` библиотека не удаляет; их MAY удалять оператор.

```elixir
{Core.PubSub.MqSubscriberReliable.Supervisor,
 enabled: true,
 component: "orders_dlq",
 name: ProjectIngest.<Source>.DlqSubscribers,
 dlq_writer:
   {Core.Mq.Dlq.Writer,
    repo: Keyword.fetch!(opts, :repo),
    subscriber_name: Core.Mq.SubscriberName.new!("project.orders"),
    name: ProjectIngest.<Source>.DlqRewriter},
 topics: [
   [
     reader:
       {Core.Mq.Dlq.Reader,
        repo: Keyword.fetch!(opts, :repo),
        topic: Core.Mq.Topic.new!("orders"),
        subscriber_name: Core.Mq.SubscriberName.new!("project.orders"),
        name: ProjectIngest.<Source>.DlqReader},
     subscriber: [
       name: ProjectIngest.<Source>.DlqSubscriber,
       topic: "orders",
       from_message: …,
       on_message: …
     ]
   ]
 ]}
```

Разбор: алерт `MqSubscriberDlq` → запрос к `mq_dlq` (`reason`, `error`, позиция источника) →
починка обработчика или данных → `mix mq.dlq.requeue --all` / `--topic <топик>` / `--id <id>`, в
релизе — `bin/project eval 'ProjectApp.Release.dlq_requeue(:all)'`. Возвращённое, которое не
перечитывается, поднимает `MqDlqRequeuedStuck` (`deps/core/docs/rules/21-observability.md`,
«Рекомендованные алерты»).

## Идемпотентность потребителей

Доставка — **at-least-once** на каждом звене: очередь переотправляет пачку после сбоя, брокер
передоставляет неподтверждённое, планировщик повторяет задачу. Обработчик обязан переживать
повтор, и ключ идемпотентности живёт **в БД**, а не в памяти процесса.

| Потребитель | Ключ |
|---|---|
| задача с внешним эффектом (HTTP, отправка, списание) | `unique:` с идентификатором события: пары «агрегат + статус» мало, она повторяется |
| задача-команда (не реакция на событие) | набор идентификаторов агрегатов, `period` конечен — повторный запуск позже законен |
| запись, производная от события | уникальный индекс «получатель + событие-источник»; повтор даёт `{:skip, :duplicate}` |
| сброс кеша | не нужен: инвалидация идемпотентна по своей природе |

- `unique` защищает от дублирующего **enqueue** (два прогона периодической задачи), а не от
  повторного выполнения ретрая: от него защищает переход статуса агрегата под optimistic lock
  хранилища событий.
- Задача, которая только меняет состояние в БД, идемпотентна, если мутация агрегата проверяет
  текущий статус и отдаёт `{:error, _}` / no-op на повторе.

```elixir
# задача с внешним эффектом — event_id в ключе: order_id + status повторяются при переоткате
use Oban.Worker,
  queue: :notifications,
  max_attempts: 10,
  unique: [period: :infinity, keys: [:order_id, :status, :event_id]]

# задача-команда — события нет, period конечен; args %{"order_ids" => [...]} либо %{"order_id" => id}
use Oban.Worker,
  queue: :notifications,
  unique: [period: 60, states: :incomplete, keys: [:order_ids, :order_id]]
```

Обработчик MUST быть готов и к **перестановке** относительно других топиков: порядок
гарантирован только внутри одной топик-группы. Контракт исхода обработчика подписчика и выход в
DLQ — `deps/core/docs/rules/14-events-outbox.md`, «Идемпотентность потребителей».

## Конфигурация

Тумблер и tunables очереди (`enabled`, `batch_size`, `poll_interval_ms`, `idle_min_ms`, …) живут
в `config/runtime.exs` под ключом `config :project, Core.Outbox.Supervisor` и читаются из env
(`17-otp-concurrency.md`, «Тумблер компонента»). Библиотека из этого ключа не читает ничего: опции
дерева собирает `ProjectApp.Application.outbox_opts/0` (`17-otp-concurrency.md`, «Готовое дерево без
корня»); их состав — moduledoc `Core.Outbox.Supervisor`.

| Ключ | Что задаёт |
|---|---|
| `OUTBOX_ENABLED` | поднимать ли дерево очереди (`enabled:`) |
| `OUTBOX_POLL_INTERVAL` | потолок backoff и safety poll: записи других нод поллер видит только опросом |
| `OUTBOX_IDLE_MIN` | стартовый backoff на пустой выборке и сбое |
| `OUTBOX_BATCH_SIZE`, `OUTBOX_LOCK_DURATION`, `OUTBOX_MAX_ATTEMPTS` | пачка, аренда `:in_work`, порог `:failed` по record-отказам |
| `OUTBOX_PUBLISHED_TTL`, `OUTBOX_CLEANER_INTERVAL` | что и как часто убирает cleaner |
| `OUTBOX_REFERENCE_PREFIX` | префикс producer reference writer'а очереди — опция `writer:` элемента `pollers:` |
| `OUTBOX_ALLOW_CLUSTER` | разрешить старт при `DNS_CLUSTER_QUERY` ценой порядка |

- Длительности (`OUTBOX_POLL_INTERVAL`, `OUTBOX_IDLE_MIN`, `OUTBOX_LOCK_DURATION`,
  `OUTBOX_PUBLISHED_TTL`, `OUTBOX_CLEANER_INTERVAL`) MUST задаваться строкой с единицей (`"50ms"`,
  `"1h30m"`, `"7d"`) и разбираться `Core.DurationParser.parse!/2` в единицу ключа (`*_ms` /
  `*_seconds`): голое число и неточная конвертация (`"1500ms"` → секунды) роняют старт, а не
  усекаются молча.
- Окно до `:failed` задаёт тройка `OUTBOX_IDLE_MIN` / `OUTBOX_POLL_INTERVAL` /
  `OUTBOX_MAX_ATTEMPTS` (`deps/core/docs/rules/14-events-outbox.md`, «Poller scheduling»).
  Считает оно только record-отказы: недоступность брокера `attempts` не расходует, и
  подгонять окно под время рестарта брокера не нужно. Затянувшийся transport-отказ виден по
  `OutboxOldestNewHigh`; записи, накопившие попытки до обновления, могут исчерпать порог
  на первом record-отказе.
- `cluster_query:` MUST задаваться явно и там, где кластеризации нет: база `cluster_query: nil` в
  общей части блока очереди `config/runtime.exs`, значение `DNS_CLUSTER_QUERY` — в prod-блоке. Без
  дефолта забытый ключ роняет старт включённой очереди, а не снимает проверку единственности молча.

  ```elixir
  # config/runtime.exs
  config :project, Core.Outbox.Supervisor, cluster_query: nil, enabled: outbox_enabled?, ...

  if config_env() == :prod do
    config :project, Core.Outbox.Supervisor, cluster_query: System.get_env("DNS_CLUSTER_QUERY")
  end
  ```

- В `:test` runtime-блок очереди пропускается, overlay в `config/test.exs` —
  `config :project, Core.Outbox.Supervisor, enabled: false`: выключенному дереву прочие опции не
  нужны, оно отвечает `:ignore`, и wake после вставки никого не будит.
- Репозиторий очереди дерево берёт из `Core.Config.outbox_repo/0` — того же ключа, которым пишут
  записи; опции `repo:` у дерева нет
  (`deps/core/docs/adr/0050-outbox-tree-one-repo-disabled-bare.md`).

## Runbook: записи в `:failed`

Cleaner удаляет только `published`, поэтому `:failed` копятся, пока их не разберёт оператор.
В `:failed` попадают только record-отказы: запись, которую writer отверг как неотправляемую,
включая коды брокера `{:error_code, 2 | 10}` (`CORRUPT_MESSAGE`, `MESSAGE_TOO_LARGE`).
Причину transport-отказа (`class=transport` в логе и telemetry) оператор ищет в брокере и
сети, а не в `errors` строки.

Алерты — `OutboxQueueFailedGrowing`, `OutboxFailedDelivery` (record-терминал),
`OutboxOldestNewHigh` (в том числе затянувшийся transport-отказ)
(`deps/core/docs/rules/21-observability.md`, «Рекомендованные алерты»).

1. Причина — колонка `errors` таблицы `outbox` (список `{attempt, message}`, только
   record-отказы) и лог поллера `"Outbox окончательно провален: ... class=record"`.
   Transport-причина в `errors` не пишется: её даёт лог `class=transport` и событие
   `[:outbox, :delivery, :failure]` (`class`, `topic`). Читать MUST до шага 3: возврат в
   очередь историю очищает.
2. Починить источник отказа: формат нагрузки, ключ или заголовки записи (record); брокер,
   топик, права (transport — очередь при этом продолжает ждать в backoff, `requeue` не нужен).
3. Вернуть в очередь: `mix outbox.requeue --all` либо `--id <uuid>` (задача приезжает с
   библиотекой; что она меняет в записи — `deps/core/docs/rules/14-events-outbox.md`,
   «Порядок доставки»), в релизе — `bin/project eval 'ProjectApp.Release.outbox_requeue(:all)'`
   (`10-architecture.md`, «Задачи релиза»).

Удалять записи `:failed` руками MUST NOT: строка — единственный след недоставленного события.
Порядок доставки для возвращённых записей **не** восстанавливается: сообщения, шедшие за ними,
уже опубликованы. Если порядок критичен — вместе с возвратом нужен пересчёт состояния
получателем.

## Runbook: восстановление базы

База, восстановленная на момент T, отстаёт от топиков: их позиции впереди базы, и события после T,
которых в базе больше нет, подписчики уже прочли. Топики приложения поэтому удаляются и
пересоздаются, а события окна возвращаются в них из хранилища событий.

1. Восстановить базу на момент T; удалить и пересоздать топики приложения.
2. Переопубликовать окно: `bin/project eval 'ProjectApp.Release.outbox_republish_since(~U[...])'`
   (`10-architecture.md`, «Задачи релиза»). `since` — начало окна, которое снова должно лежать в
   топиках.
3. Сверить вывод: строка на каждый найденный топик, `0` — топик найден, событий окна нет. Топика
   нет в выводе — его outbox-модуль не среди модулей приложения, и события его агрегата не
   вернулись. Агрегат с `outbox: :none` пропускается штатно.

Свой обход `es_events` или сборка записей руками MUST NOT: запись собирает библиотека так же, как
на пути записи (`deps/core/docs/rules/14-events-outbox.md`, «Порядок доставки»). Записи `:new`
восстановленной базы уходят в топик вместе с окном, поэтому событие окна подписчик MAY получить
дважды — обработчик переживает повтор («Идемпотентность потребителей»).

## Связанные правила

- Агрегаты и кодеки событий — `11-domain.md`
- Ошибки на границе MQ — `12-errors.md`
- Запись состояния и событий в одной транзакции — `deps/core/docs/rules/13-repos.md`
- Инвалидация кеша по событиям — `16-caching.md`
- Дерево процессов и тумблеры — `17-otp-concurrency.md`
- Append-only таблицы — `18-migrations.md`
- Golden-фикстуры и тесты идемпотентности — `19-testing.md`
- Метрики и алерты очереди — `21-observability.md`
