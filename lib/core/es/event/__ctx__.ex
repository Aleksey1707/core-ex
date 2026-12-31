alias Core.Es.Event

defmodule Event.Operation do
  @moduledoc """
  Операция в `%Context{}` — ключ `:operation_id`.

  Значение из контекста получают все события, записанные с этим контекстом (ADR-0081). Без него
  библиотека создаёт операцию на внешнюю транзакцию сама, и наружу этот id не отдаётся: несколько
  транзакций одного действия делит одна операция, только если usecase положил её сюда.
  """

  use Core.Context.Accessor,
    key: :operation_id,
    type: Core.Es.Event.OperationID
end

defmodule Event.Session do
  @moduledoc """
  Сеанс инициатора в `%Context{}` — ключ `:session_id`.

  Кладёт приложение — своим web-плагом: что считать сеансом, библиотека не знает (ADR-0081).
  Значение получают все события, записанные с этим контекстом; у операции Системы сеанса нет.
  """

  use Core.Context.Accessor,
    key: :session_id,
    type: Core.Es.Event.SessionID
end

defmodule Event.Basis do
  @moduledoc """
  Основание в `%Context{}` — ключ `:basis_id`: операция события, на которое реагирует
  обработчик.

  Значение получают все события, записанные с этим контекстом (ADR-0081). У операции по запросу
  пользователя основания нет.
  """

  use Core.Context.Accessor,
    key: :basis_id,
    type: Core.Es.Event.OperationID
end
