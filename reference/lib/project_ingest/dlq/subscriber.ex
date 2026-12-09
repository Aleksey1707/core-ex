defmodule ProjectIngest.Dlq.Subscriber do
  @moduledoc """
  Подписчик перечитывания Postgres DLQ входа: тот же `from_message`/`on_message`, что у
  `ProjectIngest.Source.Subscriber`, но отдельный процесс.

  Имя подписчика — адрес доставки: общий процесс с исходным топиком смешал бы два цикла чтения,
  а `subscriber_name:` DLQ остаётся именем компонента — по нему читатель отличает записи входа
  от чужих записей того же топика.

  Интервал опроса — секунда, а не меньше: пустой `get` DLQ-читателя идёт запросом в базу, а
  `requeued`-записи появляются только командой оператора
  (`docs/rules/app/14-events-outbox.md`, «DLQ в Postgres»).
  """

  alias ProjectIngest.Source.Subscriber, as: Source

  @poll_interval_ms 1_000

  @doc "Опции подписчика перечитывания: те же функции разбора и обработки, своё имя."
  @spec opts() :: keyword()

  def opts do
    Source.opts()
    |> Keyword.put(:name, __MODULE__)
    |> Keyword.put(:poll_interval_ms, @poll_interval_ms)
  end
end
