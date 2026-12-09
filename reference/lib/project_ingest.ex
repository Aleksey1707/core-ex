defmodule ProjectIngest do
  @moduledoc """
  Граница входа внешней системы: подключение, чтение, разбор её формата и DLQ.

  Домен здесь не решается: разобранные значения уходят в usecases контекста заказов. Исходящие
  вызовы чужих систем и реакции на события своего приложения живут у владельца операции, а не
  здесь.
  """

  use Boundary,
    deps: [Project.ContextFactory, Project.Domain.Orders],
    exports: [Dlq.Supervisor, Errors, Source.Supervisor],
    check: [aliases: true]
end
