defmodule Consumer.Infra.PromEx do
  @moduledoc "PromEx-модуль фикстуры: настоящие опции плагина для проверки выгрузок core."

  use PromEx,
    otp_app: :consumer

  @impl true
  def plugins do
    [
      {Core.Outbox.PromEx, metric_prefix: [:consumer, :outbox], poll_rate: 5_000},
      PromEx.Plugins.Beam
    ]
  end

  @impl true
  def dashboard_assigns, do: [datasource_id: "prometheus"]
end
