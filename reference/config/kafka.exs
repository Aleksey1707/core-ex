import Config

# Tagged-прогон `make reference-kafka`: живой Kafka. Обычная сборка и `make reference-check`
# этот файл не читают — клиента `:brod` в них нет.

config :project,
  broker: :kafka,
  kafka_client: :project_reference_kafka,
  kafka_endpoints: [{~c"localhost", String.to_integer(System.get_env("KAFKA_PORT", "9093"))}]

config :project, Project.Infra.DAO,
  database: "project_reference_kafka",
  pool_size: 5,
  log: false

config :project, Core.Outbox.Supervisor, enabled: false
config :project, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project, Project.Domain.Orders.Order.Process, enabled: false
config :project, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

config :project, ProjectIngest.Source.Supervisor,
  enabled: true,
  reader: {Core.Mq.Kafka.Reader, client: :project_reference_kafka, repo: Project.Infra.DAO, initial_offset: :earliest}

config :project, ProjectIngest.Dlq.Supervisor, enabled: true
