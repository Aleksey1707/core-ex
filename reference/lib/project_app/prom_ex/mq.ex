defmodule ProjectApp.PromEx.Mq do
  @moduledoc "Провайдеры списков MQ-читателей; в профиле `app-crud` их нет."

  @doc "Читатели RabbitMQ Stream."
  @spec stream_readers() :: [map()]

  def stream_readers, do: []

  @doc "Читатели Kafka."
  @spec kafka_readers() :: [map()]

  def kafka_readers, do: []

  @doc "Читатели DLQ."
  @spec dlq_readers() :: [map()]

  def dlq_readers, do: []
end
