import Config

config :core,
  otp_app: :project,
  dao: Project.Infra.DAO,
  codec: Project.Codec.Internal,
  telemetry_prefix: [:project],
  tz: "Etc/UTC",
  clock: Core.Clock.System

config :project, ecto_repos: [Project.Infra.DAO]

config :project, Project.Infra.DAO,
  priv: "priv/repo",
  username: "core",
  password: "core",
  hostname: "localhost",
  port: String.to_integer(System.get_env("POSTGRES_PORT", "5433"))

config :project, Project.Authz,
  impl: Project.Authz.Stub,
  namespaces: {ProjectApp, :authz_namespaces, []}

# Брокер tagged-прогона (`make reference-stream`/`reference-kafka`). Пусто — дерево
# приложения не поднимает соединение и клиента, и обычная сборка остаётся без optional-клиентов.
config :project, :broker, nil

config :project, Core.Outbox.Supervisor, enabled: false
config :project, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project, Project.Domain.Orders.Order.Process, enabled: true

# Дерево реакции демонстрирует тот же список подписчиков, что гоняет `Core.Outbox.Test.drain/2`;
# живой брокер у него не поднимается.
config :project, Project.Domain.Orders.Order.Reaction.Supervisor,
  enabled: false,
  context_factory: &Project.ContextFactory.system/0

# В check/test источник читает fake-читатель; живой Stream/Kafka — только в tagged-окружениях.
# `repo:` деревьев DLQ приходит опцией компонента, а не литералом в `ProjectIngest`
# (`docs/rules/app/10-architecture.md`, «Boundary»).
config :project, ProjectIngest.Source.Supervisor,
  enabled: false,
  repo: Project.Infra.DAO,
  context_factory: &Project.ContextFactory.system/0

# Перечитывание Postgres DLQ входа включается независимо от источника: возвращённые записи
# разбираются и при остановленном чтении внешней системы.
config :project, ProjectIngest.Dlq.Supervisor,
  enabled: false,
  repo: Project.Infra.DAO,
  context_factory: &Project.ContextFactory.system/0

config :logger, level: :warning

if config_env() in [:test, :check, :stream, :kafka] do
  import_config "#{config_env()}.exs"
end
