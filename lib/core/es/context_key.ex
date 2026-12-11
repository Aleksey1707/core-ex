defmodule Core.Es.ContextKey do
  @moduledoc """
  Ключи конверта события в `%Context{}`: операция, сеанс инициатора и основание.

  Модули — аксессоры `Core.Context.Accessor` для ключей `:operation_id`, `:session_id`,
  `:basis_id`; значения проставляет `Core.Es.Operation.stamp/2` до записи события. Ключи
  принадлежат ES, поэтому живут здесь, а не в `Core.Context` (ADR-0111).
  """
end
