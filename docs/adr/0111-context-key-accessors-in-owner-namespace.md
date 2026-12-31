# Аксессоры ключей контекста живут у владельца ключа

Заменён ADR-0126 (`0126-context-accessors-in-owner-ctx-file.md`): аксессоры ключей Context
живут в `<owner>/__ctx__.ex` и называются `<Owner>.<Ключ>`; библиотечные —
`Core.Es.Event.{Operation,Session,Basis}`, прикладной текущий пользователь —
`<Aggregate>.Current`.

`Core.Context.{Operation,Session,Basis}` переезжают в `Core.Es.ContextKey.{Operation,Session,Basis}`:
аксессор ключа библиотеки живёт в namespace подсистемы, которая ключ читает. Форма имени —
`<Владелец>.ContextKey.<Ключ>`; она общая для обоих ярусов, поэтому прикладной
`<Aggregate>.CurrentUser` становится `<Aggregate>.ContextKey.CurrentUser`. Заменяет пункт
«Аксессоры контекста» ADR-0081; нормы — `docs/rules/11-domain.md`, «Context»;
`docs/rules/app/11-domain.md`, «Context»; `docs/rules/app/10-architecture.md`, «Состав контекста».

## Контекст

- ADR-0081 добавил в конверт события `operation_id`, `session_id` и `basis_id`, а их источники в
  `%Context{}` назвал `Core.Context.Operation`, `Core.Context.Session`, `Core.Context.Basis`.
  Вопрос владения namespace тогда не рассматривался.
- `%Context{}` — generic-носитель, который не знает, что в нём лежит. Аксессоры конверта —
  контракт ES: их читает `Core.Es.Operation.stamp/2` на каждом пути записи, а `Session` кладёт
  web-слой потребителя. Ребро `Core.Context.* → Core.Es.Event.*` развернуло зависимость: носитель
  знает подсистему.
- Прецедент уже есть: `Core.Repo.Sc` хранит в контексте ключ `:shadow_copy`, но живёт в
  `Core.Repo`, а не в `Core.Context`.
- Ключи (`:operation_id`, `:session_id`, `:basis_id`), конверт и колонки `es_events` не меняются:
  миграции данных нет. Модули выпущены в 0.16.0, поэтому ренейм — ломающее изменение контракта.
- `docs/rules/app/11-domain.md` уже предписывает прикладному аксессору место — каталог агрегата
  учётной записи или `Project.Auth`; имя `CurrentUser` там же названо. Новая форма распространяет
  на него то же правило.
- `boundary_lint` разбирает AST и разрешает `use` через `alias`; правило формы проверяется
  детерминированно, без грепа.

## Рассмотренные варианты

### Оставить в `Core.Context`

Носитель продолжает знать подсистему, а `Core.Context` остаётся местом, куда складывают ключи
любой природы. Отклонено: зависимость направлена снизу вверх, и следующая подсистема повторит
решение.

### `Core.Es.Event.{Operation,Session,Basis}`

Зеркалит поля `%Es.Event{}`, но читатель ключей — `Core.Es`, а не `Event`; аксессор используется
до того, как событие построено. Отклонено.

### `Core.Es.{Operation,Session,Basis}Accessor`

`Accessor` — имя механизма, а не предмета; в имени нет «контекста», а суффикс разошёлся бы с
прикладным `CurrentUser`. `OperationAccessor` читается как аксессор к `Core.Es.Operation`.
Отклонено.

### `Core.Es.ContextAccessor.*`

«ContextAccessor» называет механизм вместо предмета и путается с builder'ом
`Core.Context.Accessor`. Отклонено.

### Переименовать builder `Core.Context.Accessor`

`ContextManager` не говорит, чем управляет; суффикс `CM` — придуманная аббревиатура; ренейм
ломает всех потребителей. Отклонено.

### Норма только для библиотечных ключей

Прикладной аксессор — тот же `use Core.Context.Accessor`, и оставлять две формы значит объяснять,
почему `CurrentUser` не подчиняется правилу. Отклонено: норма общая, владелец у яруса свой.

### Без линтера

Правило механическое — «предпоследний сегмент имени модуля с `use Core.Context.Accessor` равен
`ContextKey`», а `boundary_lint` уже разбирает AST и разрешает `alias`. Отклонено: норма без
проверки размоется.

### `@deprecated`-модули на один выпуск

В Elixir депрекация есть у функций, а не у модулей: пришлось бы держать шесть функций-делегатов на
модуль. API 0.x, замена — поиск-замена. Отклонено: ренейм жёсткий.

### `Core.Es.ContextKey.{Operation,Session,Basis}` (принято)

`ContextKey` называет предмет — ключ контекста; `Core.Es` — владельца; листья — термины
`CONTEXT.md`. Имя снимает двусмысленность с `Core.Es.Operation` (штампом) и генерализуется в
`<Владелец>.ContextKey.<Ключ>`.

## Решение

- `Core.Context.Operation`, `Core.Context.Session`, `Core.Context.Basis` →
  `Core.Es.ContextKey.Operation`, `Core.Es.ContextKey.Session`, `Core.Es.ContextKey.Basis`.
  Ключи, типы значений, конверт и `es_events` не меняются.
- `Core.Context` и `Core.Context.Accessor` остаются на месте и конкретных ключей не держат;
  `Core.Repo.Sc` не двигается.
- Норма формы — `MUST` в `docs/rules/11-domain.md`, «Context»: модуль с
  `use Core.Context.Accessor` называется `<Subsystem>.ContextKey.<Name>`, а у аккаунта-агрегата —
  `<Aggregate>.ContextKey.<Name>`. Владелец у яруса свой: у библиотеки — подсистема; у
  приложения — подсистема `Project.Auth` или каталог агрегата учётной записи.
- Прикладной аксессор переезжает вместе с именем: `<Aggregate>.CurrentUser` →
  `<Aggregate>.ContextKey.CurrentUser`, путь `<aggregate>/current_user.ex` →
  `<aggregate>/context_key/current_user.ex`; `Project.Auth.CurrentUser` →
  `Project.Auth.ContextKey.CurrentUser`. В дерево `docs/rules/app/10-architecture.md` добавляется
  `context_key/<key>.ex`.
- Новое правило `context-key` в `scripts/boundary_lint.exs`, оба режима (library и `--consumer`),
  только `lib/`: предпоследний сегмент имени модуля с `use Core.Context.Accessor` — `ContextKey`.
  Тесты правила — в `test/scripts/boundary_lint_test.exs`.
- Переход жёсткий, без `@deprecated`-модулей. CHANGELOG — «Ломающие изменения контракта», финальный
  выпуск 0.19.0. `CONTEXT.md` не меняется: «Операция», «Основание», «Сеанс инициатора» уже определены.

## Последствия

- Потребитель меняет вызовы: `Core.Context.Session.put/2` → `Core.Es.ContextKey.Session.put/2` и
  так же остальные два; прикладной аксессор переезжает в `context_key/` и меняет имя, ссылки
  `exports`, фабрики контекста и boundary обновляются.
- `Core.Context` больше не знает ES: ребро зависимости идёт только `Core.Es → Core.Context`.
- `make boundary-check` и `make consumer-check` проверяют форму детерминированно; новая норма
  держится не ревью.
- Цена: ломающий ренейм публичного API, правка app-нормы и раскладки потребителя, обновление
  тестов линтера и документации. Данные и wire не мигрируют.
