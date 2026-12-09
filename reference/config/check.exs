import Config

config :project, Project.Infra.DAO,
  database: "project_reference_check",
  pool_size: 5,
  log: false

config :project, Core.Outbox.Supervisor, enabled: false
config :project, Core.Es.Projection.Supervisor, enabled: false, await: :inline
config :project, Project.Domain.Orders.Order.Process, enabled: false
config :project, Project.Domain.Orders.Order.Reaction.Supervisor, enabled: false

config :project, ProjectIngest.Source.Supervisor,
  enabled: true,
  reader: {ProjectTest.SourceReader, []}

# Приёмка гоняет цикл перечитывания явным `run_once/1`: фоновый опрос не должен забрать
# возвращённую запись раньше проверки.
config :project, ProjectIngest.Dlq.Supervisor, enabled: true, poll_interval_ms: 600_000
