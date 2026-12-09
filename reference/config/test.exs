import Config

config :core, clock: Core.Clock.Test

config :project_app, Project.Infra.DAO,
  database: "project_reference_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 5,
  queue_target: 5_000,
  log: false

config :project_app, Core.Outbox.Supervisor, enabled: false
config :project_app, Core.Es.Projection.Supervisor, enabled: false, await: :inline
