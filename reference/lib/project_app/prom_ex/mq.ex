defmodule ProjectApp.PromEx.Mq do
  @moduledoc """
  Провайдеры списков MQ-читателей: те же списки, что у деревьев подписчиков.

  Как `watch_list/0`, список склеен из объявлений контекстов (`stream_readers/0`,
  `kafka_readers/0`, `dlq_readers/0`) и корней `ProjectIngest.Source.Supervisor` и
  `ProjectIngest.Dlq.Supervisor`; своей метки у читателя нет.
  """

  alias ProjectIngest.Dlq.Supervisor, as: Dlq
  alias ProjectIngest.Source.Supervisor, as: Ingest

  @doc "Читатели RabbitMQ Stream."
  @spec stream_readers() :: [map()]

  def stream_readers, do: readers(& &1.stream_readers()) ++ Ingest.stream_readers()

  @doc "Читатели Kafka."
  @spec kafka_readers() :: [map()]

  def kafka_readers, do: readers(& &1.kafka_readers()) ++ Ingest.kafka_readers()

  @doc "Читатели DLQ."
  @spec dlq_readers() :: [map()]

  def dlq_readers, do: readers(& &1.dlq_readers()) ++ Ingest.dlq_readers() ++ Dlq.dlq_readers()

  # ---

  defp readers(provider), do: Enum.flat_map(ProjectApp.contexts(), provider)
end
