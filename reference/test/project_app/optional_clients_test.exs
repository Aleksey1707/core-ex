defmodule ProjectApp.OptionalClientsTest do
  @moduledoc "Сборка reference без optional-клиентов брокеров — до и после старта приложения."

  use ExUnit.Case,
    async: true

  @optional [Core.Mq.Stream.Connection, Core.Mq.Stream.Reader, Core.Mq.Kafka.Writer, Core.Mq.Kafka.Reader]

  test "адаптеры RabbitMQ Stream и Kafka отсутствуют" do
    for module <- @optional, do: refute(Code.ensure_loaded?(module), "optional-клиент собран: #{inspect(module)}")
  end

  test "старт приложения не подтянул optional-клиенты" do
    assert Process.whereis(ProjectApp.Supervisor) != nil

    for module <- @optional,
        do: refute(Code.ensure_loaded?(module), "старт загрузил optional-клиент: #{inspect(module)}")
  end
end
