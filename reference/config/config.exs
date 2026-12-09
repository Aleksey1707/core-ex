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

# Брокер tagged-прогона (`make reference-stream`/`reference-kafka`). Пусто — дерево
# приложения не поднимает соединение и клиента, и обычная сборка остаётся без optional-клиентов.
config :project_app, :broker, nil

config :project_app, Core.Outbox.Supervisor, enabled: false
config :project_app, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project_app, Project.Domain.Orders.Order.Process, enabled: true

# Дерево реакции демонстрирует тот же список подписчиков, что гоняет `Core.Outbox.Test.drain/2`;
# живой брокер у него не поднимается.
config :project_app, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

# В check/test источник читает fake-читатель; живой Stream/Kafka — только в tagged-окружениях.
# `repo:` деревьев DLQ приходит опцией компонента, а не литералом в `ProjectIngest`
# (`docs/rules/app/10-architecture.md`, «Boundary»).
config :project_app, ProjectIngest.Source.Supervisor,
  enabled: false,
  repo: Project.Infra.DAO,
  context_factory: &ProjectApp.ContextFactory.system/0

# Перечитывание Postgres DLQ входа включается независимо от источника: возвращённые записи
# разбираются и при остановленном чтении внешней системы.
config :project_app, ProjectIngest.Dlq.Supervisor,
  enabled: false,
  repo: Project.Infra.DAO,
  context_factory: &ProjectApp.ContextFactory.system/0

config :logger, level: :warning

if config_env() in [:test, :check, :stream, :kafka] do
  import_config "#{config_env()}.exs"
end
