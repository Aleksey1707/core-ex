import Config

config :core, clock: Core.Clock.Test

config :project_app, ProjectApp.PromEx, disabled: true

config :project_app, Project.Infra.DAO,
  database: "project_reference_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 5,
  queue_target: 5_000,
  log: false

config :project_app, Core.Outbox.Supervisor, enabled: false
config :project_app, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project_app, Project.Domain.Orders.Order.Process, enabled: false
config :project_app, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

config :project_app, ProjectIngest.Source.Supervisor,
  enabled: true,
  reader: {ProjectTest.SourceReader, []}

# Дерево перечитывания поднято, но фоновый опрос выключен на время теста: цикл гоняется явным
# `run_once/1`, и возвращённая запись не должна уйти раньше проверки.
config :project_app, ProjectIngest.Dlq.Supervisor, enabled: true, poll_interval_ms: 600_000
