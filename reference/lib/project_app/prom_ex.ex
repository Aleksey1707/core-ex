defmodule ProjectApp.PromEx do
  @moduledoc "Плагины метрик reference-приложения."

  use PromEx, otp_app: :project_app

  @impl true
  def plugins do
    [
      {Core.Outbox.PromEx, poll_rate: 5_000},
      {Core.Mq.PromEx,
       poll_rate: 5_000, dlq_repo: Project.Infra.DAO, dlq_readers: {ProjectApp.PromEx.Mq, :dlq_readers, []}},
      {Core.Es.PromEx,
       poll_rate: 5_000,
       projections: {ProjectApp.Application, :projection_opts, []},
       processes: {ProjectApp.Application, :processes, []}},
      {Core.Workers.PromEx, poll_rate: 5_000, watch: {ProjectApp.Application, :watch_list, []}}
    ]
  end
end
