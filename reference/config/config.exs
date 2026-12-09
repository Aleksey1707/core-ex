import Config

config :core,
  otp_app: :project_app,
  dao: Project.Infra.DAO,
  codec: Project.Codec.Internal,
  telemetry_prefix: [:project_app],
  tz: "Etc/UTC",
  clock: Core.Clock.System

config :project_app, ecto_repos: [Project.Infra.DAO]

config :project_app, Project.Infra.DAO,
  priv: "priv/repo",
  username: "core",
  password: "core",
  hostname: "localhost",
  port: String.to_integer(System.get_env("POSTGRES_PORT", "5433"))

config :project_app, Project.Authz, Project.Authz.Stub

config :project_app, Core.Outbox.Supervisor, enabled: false
config :project_app, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project_app, Project.Domain.Orders.Order.Process, enabled: true

# Живого читателя брокера у reference пока нет (расширение 07/08); дерево реакции демонстрирует
# тот же список подписчиков, что гоняет `Core.Outbox.Test.drain/2`.
config :project_app, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

# Живой RabbitMQ Stream у источника появится в 10; в check/test вместо него fake-читатель.
config :project_app, ProjectIngest.Source.Supervisor,
  enabled: false,
  context_factory: &ProjectApp.ContextFactory.system/0

config :logger, level: :warning

if config_env() in [:test, :check, :stream, :kafka] do
  import_config "#{config_env()}.exs"
end
