defmodule Core.Outbox.Delivery.Failure do
  @moduledoc """
  Отказ доставки записи outbox с классом.

  `:transport` — до записи не дошло: брокер недоступен, producer setup не прошёл,
  публикация не подтверждена. `attempts` записи не растёт, запись возвращается в очередь.

  `:record` — запись отвергнута как неотправляемая: ошибка кодирования, невалидная
  нагрузка/ключ/заголовки. `attempts` растёт, действует `max_attempts` и fail-stop.

  `error` — исходная ошибка модуля доставки или writer'а.
  """

  @enforce_keys [:class, :error]
  defstruct [:class, :error]

  @type class :: :transport | :record
  @type t :: %__MODULE__{class: class(), error: Core.Error.t()}
end
