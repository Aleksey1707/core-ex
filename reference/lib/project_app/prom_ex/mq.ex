defmodule ProjectApp.PromEx.Mq do
  @moduledoc "Провайдеры списков MQ-читателей: те же списки, что у деревьев подписчиков."

  alias ProjectIngest.Source.Supervisor, as: Ingest

  @doc "Читатели RabbitMQ Stream."
  @spec stream_readers() :: [map()]

  def stream_readers, do: Ingest.stream_readers()

  @doc "Читатели Kafka."
  @spec kafka_readers() :: [map()]

  def kafka_readers, do: Ingest.kafka_readers()

  @doc "Читатели DLQ."
  @spec dlq_readers() :: [map()]

  def dlq_readers, do: Ingest.dlq_readers()
end
