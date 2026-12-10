defmodule Core.Cache.ReadRepo.Runtime do
  @moduledoc false

  alias Core.Cache.Telemetry
  alias Core.Config
  alias Core.Otel

  require Logger

  @cache_opts ~w(store timeout log telemetry_options)a

  @doc false
  @spec get(module(), term(), Core.Version.expected(), Core.Context.t(), keyword()) :: Core.Result.t()

  def get(facade, id, version, context, opts) do
    config = Config.cache!(facade)
    {store, store_opts} = store(config, opts)

    if version == :current and cacheable_opts?(store_opts),
      do: cached(facade, store, config[:ttl_ms], id, version, context, store_opts),
      else: store.get(id, version, context, store_opts)
  end

  @doc false
  @spec call(module(), atom(), [term()], keyword()) :: term()

  def call(facade, fun, args, opts) do
    config = Config.cache!(facade)
    {store, store_opts} = store(config, opts)

    apply(store, fun, args ++ [store_opts])
  end

  # ---

  defp cached(facade, store, ttl_ms, id, version, context, opts) do
    cache = facade.cache()
    key = {facade, id}
    ctx = Otel.ctx()
    metadata = Logger.metadata()

    fallback = fn ->
      read(store, id, version, context, opts, ctx, metadata, ttl_ms)
    end

    case fetch(cache, key, fallback) do
      {:ok, result} ->
        emit(cache, :hit)
        result

      {:commit, result} ->
        emit(cache, :miss)
        result

      {:ignore, {:error, reason}} ->
        emit(cache, :store_error)
        {:error, reason}

      {:ignore, {:raised, kind, reason, stacktrace}} ->
        emit(cache, :store_error)
        :erlang.raise(kind, reason, stacktrace)

      {:error, _reason} ->
        emit(cache, :cache_error)
        store.get(id, version, context, opts)
    end
  end

  defp read(store, id, version, context, opts, ctx, metadata, ttl_ms) do
    in_caller_env(ctx, metadata, fn ->
      case store.get(id, version, context, opts) do
        {:ok, value} -> {:commit, {:ok, value}, expire: ttl_ms}
        {:error, reason} -> {:ignore, {:error, reason}}
      end
    end)
  catch
    kind, reason -> {:ignore, {:raised, kind, reason, __STACKTRACE__}}
  end

  defp in_caller_env(ctx, metadata, fun) do
    own = Logger.metadata()
    :ok = Logger.metadata(metadata)

    try do
      Otel.with_ctx(ctx, fun)
    after
      :ok = Logger.reset_metadata(own)
    end
  end

  defp fetch(cache, key, fallback) do
    if Code.ensure_loaded?(Core.Cache.ReadRepo.Cache),
      do: cache_fetch(cache, key, fallback),
      else: {:error, :unavailable}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp cache_fetch(cache, key, fallback) do
    # Модуля адаптера нет, когда библиотека собрана без Cachex: прямой вызов дал бы
    # предупреждение компилятора у потребителя без клиента.
    # credo:disable-for-next-line Credo.Check.Refactor.Apply
    apply(Core.Cache.ReadRepo.Cache, :fetch, [cache, key, fallback])
  end

  defp store(config, opts) do
    {Keyword.get(opts, :store, config[:store]), Keyword.delete(opts, :store)}
  end

  defp cacheable_opts?(opts) do
    Enum.all?(Keyword.keys(opts), &(&1 in @cache_opts))
  end

  defp emit(cache, result) do
    name = inspect(cache)
    Logger.debug("cache: request cache=#{name} result=#{result}")
    Telemetry.emit_request(name, result)
  end
end
