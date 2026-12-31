# Аксессоры ключей Context — в `__ctx__.ex` владельца

Аксессор ключа `%Context{}` живёт в одном файле `<owner>/__ctx__.ex` в корне каталога владельца
и называется `<Owner>.<Ключ>` без сегмента `ContextKey`. Заменяет ADR-0111 целиком и пункт
«Аксессоры контекста» ADR-0081.

## Контекст

- ADR-0111 перенёс ключи `%Context{}` в namespace владельца формой
  `<Owner>.ContextKey.<Ключ>` и разложил приложение по `context_key/<key>.ex`.
- Владелец ключа в приложении — аккаунт-агрегат или подсистема `Project.Auth`, у библиотеки —
  `Core.Es.Event` (там типы `OperationID` и `SessionID`). Форма `ContextKey` называет механизм, а
  не владельца: `User.ContextKey.CurrentUser` читается длиннее, чем значение, и заводит
  промежуточный namespace у каждого агрегата.
- У приложения уже есть владельцы, в которых ключи адресуются коротко и по делу:
  `User.Current.get(context)`, `User.ID`; у библиотеки ключи конверта — `Core.Es.Event.Operation`,
  `Core.Es.Event.Session`, `Core.Es.Event.Basis`.
- Dunder-файлы `<owner>/__<name>__.ex` уже допустимы (`module-path`, ADR-0122): модули файла
  принадлежат владельцу каталога. `__prims__.ex` собирает примитивы, `__ctx__.ex` — аксессоры
  ключей Context.
- `Core.Es.Operation` уже занят штампом конверта (`stamp/2`), поэтому ключи конверта нельзя
  назвать `Core.Es.{Operation,Session,Basis}`.

## Рассмотренные варианты

- **Оставить `ContextKey` и только сменить раскладку.** Отвергнут: длинное имя остаётся у
  каждого вызова, а промежуточный namespace продолжает прятать владельца.
- **Один аксессор — отдельный файл `__ctx__.ex` в подкаталоге.** Отвергнут: ключей у владельца
  мало, а имя файла перестаёт говорить о владельце; один файл держит все его аксессоры.
- **Ключи библиотеки в `Core.Es.{Operation,Session,Basis}`.** Отвергнут: `Core.Es.Operation`
  занят штампом; переименовывать публичный `stamp/2` ради ключей контекста — лишняя ломка.
- **Ключи библиотеки в `Core.Es.Event.{Operation,Session,Basis}` (принято).** Владелец значения —
  `Core.Es.Event`, где объявлены `OperationID` и `SessionID`; файл — `lib/core/es/event/__ctx__.ex`,
  штамп остаётся `Core.Es.Operation.stamp/2`.
- **Ключи приложения в `<Owner>.<Ключ>` в `<owner>/__ctx__.ex` (принято).** Владелец —
  каталог аккаунта-агрегата или подсистема; текущий пользователь — `<Aggregate>.Current`, вызов —
  `User.Current.get(context)`.

## Решение

- Модуль с `use Core.Context.Accessor` MUST называться `<Owner>.<Ключ>` и лежать в
  `<owner>/__ctx__.ex` — в одном файле всех аксессоров владельца. Файл начинается с
  `alias <Owner>` (полное имя владельца), модули — верхнеуровневые `defmodule <Owner>.<Ключ>`. Сегмент `ContextKey`
  в имени и отдельный файл аксессора MUST NOT.
- У приложения текущий пользователь — `<Aggregate>.Current` (`User.Current.get(context)`) в
  каталоге агрегата; без аккаунта-агрегата — `Project.Auth.Current` в
  `lib/project/auth/__ctx__.ex`. Прочие прикладные ключи — `<Owner>.<Ключ>` тем же правилом.
- У библиотеки ключи конверта — `Core.Es.Event.Operation`, `Core.Es.Event.Session`,
  `Core.Es.Event.Basis` в `lib/core/es/event/__ctx__.ex`. `Core.Es.Operation.stamp/2` не меняется.
- `Core.Context` и `Core.Context.Accessor` остаются на месте и конкретных ключей не держат.
- Правило `context-key` в `scripts/boundary_lint.exs` (оба режима, только `lib/`) проверяет для
  модуля с `use Core.Context.Accessor` файл `__ctx__.ex`, совпадение каталога владельца с
  `Macro.underscore` имени и отсутствие сегмента `ContextKey`.
- Нормы — `docs/rules/11-domain.md`, «Context»; `docs/rules/app/11-domain.md`, «Context»;
  `docs/rules/app/10-architecture.md`, «Раскладка».

## Последствия

- Ломающий ренейм для библиотеки и потребителя: `Core.Es.ContextKey.*` → `Core.Es.Event.*`;
  прикладные `<Owner>.ContextKey.<Ключ>` → `<Owner>.<Ключ>`, `CurrentUser` → `Current`.
  Потребитель переносит файлы в `<owner>/__ctx__.ex`, обновляет вызовы, `ContextFactory` и `exports`.
- Ключи `:operation_id`, `:session_id`, `:basis_id`, конверт и `es_events` не меняются —
  миграции данных нет.
- `boundary_lint` держит форму машинно; маркер `context-key` со ссылкой на `DEBT.md` остаётся
  для осознанных отступлений.
- Цена: ещё один dunder-файл в каталоге владельца и короткое имя `<Owner>.Current` в общем
  namespace владельца; конфликт с типом `Current` у потребителя решается его переименованием.
