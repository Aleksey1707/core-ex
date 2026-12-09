import Config

# Tagged-прогон `make reference-stream`: живой RabbitMQ Stream. Обычная сборка и `make
# reference-check` этот файл не читают — клиента `:rabbitmq_stream` в них нет.

config :project_app, :broker, :rabbit_stream

config :core, Core.Mq.Stream,
  host: System.get_env("RABBITMQ_HOST", "localhost"),
  port: String.to_integer(System.get_env("RABBIT_STREAM_PORT", "5553")),
  vhost: System.get_env("RABBITMQ_VHOST", "/"),
  username: System.get_env("RABBITMQ_DEFAULT_USER", "guest"),
  password: System.get_env("RABBITMQ_DEFAULT_PASS", "guest"),
  lazy: false

config :project_app, Project.Infra.DAO,
  database: "project_reference_stream",
  pool_size: 5,
  log: false

config :project_app, Core.Outbox.Supervisor, enabled: false
config :project_app, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project_app, Project.Domain.Orders.Order.Process, enabled: false
config :project_app, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

config :project_app, ProjectIngest.Source.Supervisor,
  enabled: true,
  reader: {Core.Mq.Stream.Reader, connection: Core.Mq.Stream.Connection}

config :project_app, ProjectIngest.Dlq.Supervisor, enabled: true
