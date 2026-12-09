import Config

# Tagged-прогон `make reference-stream`: живой RabbitMQ Stream. Обычная сборка и `make
# reference-check` этот файл не читают — клиента `:rabbitmq_stream` в них нет.

config :project, :broker, :rabbit_stream

config :core, Core.Mq.Stream,
  host: System.get_env("RABBITMQ_HOST", "localhost"),
  port: String.to_integer(System.get_env("RABBIT_STREAM_PORT", "5553")),
  vhost: System.get_env("RABBITMQ_VHOST", "/"),
  username: System.get_env("RABBITMQ_DEFAULT_USER", "guest"),
  password: System.get_env("RABBITMQ_DEFAULT_PASS", "guest"),
  lazy: false

config :project, Project.Infra.DAO,
  database: "project_reference_stream",
  pool_size: 5,
  log: false

config :project, Core.Outbox.Supervisor, enabled: false
config :project, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project, Project.Domain.Orders.Order.Process, enabled: false
config :project, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

config :project, ProjectIngest.Source.Supervisor,
  enabled: true,
  reader: {Core.Mq.Stream.Reader, connection: Core.Mq.Stream.Connection}

config :project, ProjectIngest.Dlq.Supervisor, enabled: true
