defmodule Project.Infra.DAO.Migrations.CreateMqKafkaReader do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Mq.Kafka.Migration
  defdelegate down, to: Core.Mq.Kafka.Migration
end
