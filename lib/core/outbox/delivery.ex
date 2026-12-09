defmodule Core.Outbox.Delivery do
  @moduledoc """
  Контракт доставки записи outbox наружу.

  `publish_many/2` — строго по порядку списка; при первой ошибке стоп
  (`{:error, index, %Failure{}}`, index 0-based). Класс отказа — `:transport` или
  `:record` (`Core.Outbox.Delivery.Failure`): от него зависит, расходует ли запись
  попытку. Реализация, вернувшая `%Error{}` (legacy-форма), трактуется поллером
  как `:record` — transport-защиты у неё нет.

  `t()` — handle реализации, а не её модуль: модуль передаётся отдельно (`Poller` берёт
  его из опции `:delivery_module`), как `Delivery.Mq.new/2` принимает `writer_module`
  рядом с handle writer'а. Выводить модуль из `__struct__` handle MUST NOT — контракт
  структуры не требует.
  """

  alias Core.Outbox.Delivery.Failure
  alias Core.Outbox.Record
  alias Core.Result

  @type t :: term()

  @callback publish(t(), Record.t()) :: Result.unit(Failure.t())

  @callback publish_many(t(), [Record.t()]) :: :ok | {:error, non_neg_integer(), Failure.t()}
end
