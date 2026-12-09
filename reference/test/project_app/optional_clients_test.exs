defmodule ProjectApp.OptionalClientsTest do
  @moduledoc "Сборка reference без optional-клиентов брокеров."

  use ExUnit.Case, async: true

  test "адаптеры RabbitMQ Stream и Kafka отсутствуют" do
    refute Code.ensure_loaded?(Core.Mq.Stream.Connection)
    refute Code.ensure_loaded?(Core.Mq.Stream.Reader)
    refute Code.ensure_loaded?(Core.Mq.Kafka.Writer)
    refute Code.ensure_loaded?(Core.Mq.Kafka.Reader)
  end
end
