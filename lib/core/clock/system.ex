defmodule Core.Clock.System do
  @moduledoc "Системные часы: реализация `Core.Clock` по умолчанию."

  @behaviour Core.Clock

  @doc "Текущее системное время: UTC `DateTime` с микросекундами."
  @impl true
  @spec now() :: DateTime.t()

  def now, do: DateTime.utc_now(:microsecond)
end
