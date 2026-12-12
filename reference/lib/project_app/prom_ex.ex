defmodule ProjectApp.PromEx do
  @moduledoc "Плагины метрик reference-приложения."

  use PromEx,
    otp_app: :project

  @doc "Запускается ли дерево PromEx: тот же тумблер, что читает `init/1`."
  @spec enabled?() :: boolean()

  def enabled?, do: not init_opts().disabled

  @impl true
  def plugins do
    [
      {Core.Outbox.PromEx, poll_rate: 5_000},
      {Core.Mq.PromEx,
       poll_rate: 5_000,
       dlq_repo: Project.Infra.DAO,
       stream_readers: {ProjectApp.PromEx.Mq, :stream_readers, []},
       kafka_readers: {ProjectApp.PromEx.Mq, :kafka_readers, []},
       dlq_readers: {ProjectApp.PromEx.Mq, :dlq_readers, []}},
      {Core.Es.PromEx,
       poll_rate: 5_000,
       projections: {ProjectApp.Application, :projection_opts, []},
       processes: {ProjectApp.Application, :processes, []}},
      {Core.Cache.PromEx, poll_rate: 5_000, sizes: {ProjectApp.PromEx.Caches, :sizes, []}},
      {Core.Workers.PromEx, poll_rate: 5_000, watch: {ProjectApp.Application, :watch_list, []}}
    ]
  end
end
