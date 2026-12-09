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

config :logger, level: :warning

if config_env() in [:test, :check, :stream, :kafka] do
  import_config "#{config_env()}.exs"
end
