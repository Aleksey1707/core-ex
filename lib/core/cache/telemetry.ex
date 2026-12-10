defmodule Core.Cache.Telemetry do
  @moduledoc """
  Telemetry-события кешей.

  Обращения (`[:cache, :request]`) эмитят кеширующие фасады (`<ReadRepo>.Cached`);
  инвалидации (`[:cache, :invalidation]`) — только инвалидатор `Core.Cache.Invalidator`.
  Метрики собирает `Core.Cache.PromEx`.
  """

  alias Core.Telemetry

  @typedoc "Исход обращения к кешу"
  @type result :: :hit | :miss | :expired | :store_error | :cache_error

  @typedoc "Исход инвалидации кеша"
  @type invalidation_result :: :invalidated | :cleared | :broken_id

  @results ~w(hit miss expired store_error cache_error)a
  @invalidation_results ~w(invalidated cleared broken_id)a

  @doc "Имя события обращения к кешу."
  @spec request_event() :: [atom()]

  def request_event, do: Telemetry.event([:cache, :request])

  @doc "Имя события инвалидации кеша."
  @spec invalidation_event() :: [atom()]

  def invalidation_event, do: Telemetry.event([:cache, :invalidation])

  @doc "Возможные исходы обращения к кешу."
  @spec results() :: [result()]

  def results, do: @results

  @doc "Возможные исходы инвалидации кеша."
  @spec invalidation_results() :: [invalidation_result()]

  def invalidation_results, do: @invalidation_results

  @doc "Зафиксировать обращение к кешу."
  @spec emit_request(String.t(), result()) :: :ok

  def emit_request(cache, result) when is_binary(cache) and result in @results do
    :telemetry.execute(request_event(), %{count: 1}, %{cache: cache, result: result})
  end

  @doc "Зафиксировать инвалидацию кеша."
  @spec emit_invalidation(String.t(), invalidation_result()) :: :ok

  def emit_invalidation(cache, result) when is_binary(cache) and result in @invalidation_results do
    :telemetry.execute(invalidation_event(), %{count: 1}, %{cache: cache, result: result})
  end
end
