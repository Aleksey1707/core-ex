defmodule Core.Cache.ReadRepo.Runtime do
  @moduledoc false

  alias Core.Cache.Telemetry
  alias Core.Config
  alias Core.Error
  alias Core.Otel

  require Error
  require Logger

  @cache_opts ~w(store timeout log telemetry_options)a
  @unavailable ~w(no_cache not_started unavailable)a

  @doc false
  @spec get(module(), term(), Core.Version.expected(), Core.Context.t(), keyword(), {module(), atom()} | nil) ::
          Core.Result.t()

  def get(facade, id, version, context, opts, scope_fun \\ nil) do
    config = Config.cache!(facade)
    {store, store_opts} = store(config, opts)

    if version == :current and cacheable_opts?(store_opts) do
      scope = scope_value(scope_fun, context, store_opts)
      cached(facade, store, config[:ttl_ms], id, version, context, store_opts, scope)
    else
      store.get(id, version, context, store_opts)
    end
  end

  @doc false
  @spec call(module(), atom(), [term()], keyword()) :: term()

  def call(facade, fun, args, opts) do
    config = Config.cache!(facade)
    {store, store_opts} = store(config, opts)

    apply(store, fun, args ++ [store_opts])
  end

  @doc false
  @spec invalidate(module(), term()) :: Core.Result.unit()

  def invalidate(facade, id) do
    cache = facade.cache()

    with {:ok, _} <- invalidation_call(:del, [cache, gen_key(facade, id)]),
         {:ok, _} <- invalidation_call(:del, [cache, key(facade, id, nil)]) do
      Logger.debug("cache: invalidation cache=#{inspect(cache)} result=invalidated")
      :ok
    else
      {:error, reason} -> invalidation_error(:invalidate_failed, reason)
    end
  end

  @doc false
  @spec invalidate_all(module()) :: Core.Result.unit()

  def invalidate_all(facade) do
    cache = facade.cache()

    case invalidation_call(:del, [cache, epoch_key(facade)]) do
      {:ok, _} ->
        _ = invalidation_call(:clear, [cache])
        Logger.debug("cache: invalidation cache=#{inspect(cache)} result=cleared")
        :ok

      {:error, reason} ->
        invalidation_error(:invalidate_all_failed, reason)
    end
  end

  # ---

  defp invalidation_call(fun, args) do
    case cache_call(fun, args) do
      {:error, reason} when reason in @unavailable -> {:ok, nil}
      {:error, reason} -> {:error, reason}
      result -> result
    end
  end

  defp invalidation_error(code, reason) do
    cause =
      Error.app(
        code: :cache_operation_failed,
        ns: :cache,
        message: "Отказ кеша",
        detail: reason
      )

    Error.app(
      code: code,
      ns: :cache,
      message: "Не удалось сбросить кеш",
      parent: cause
    )
  end

  defp cached(facade, store, ttl_ms, id, version, context, opts, scope) do
    cache = facade.cache()
    key = key(facade, id, scope)
    markers = markers(facade, id)
    ctx = Otel.ctx()
    metadata = Logger.metadata()

    read_ctx = %{
      store: store,
      id: id,
      version: version,
      context: context,
      opts: opts,
      otel: ctx,
      metadata: metadata,
      ttl_ms: ttl_ms,
      cache: cache,
      markers: markers
    }

    fallback = fn -> read(read_ctx) end

    case attempt_fetch(cache, key, markers, ttl_ms, fallback) do
      {:ok, result, outcome} ->
        emit(cache, outcome)
        result

      {:direct} ->
        emit(cache, :miss)
        store.get(id, version, context, opts)

      {:store_error, reason} ->
        emit(cache, :store_error)
        {:error, reason}

      {:raised, kind, reason, stacktrace} ->
        emit(cache, :store_error)
        :erlang.raise(kind, reason, stacktrace)

      {:cache_error, _reason} ->
        emit(cache, :cache_error)
        store.get(id, version, context, opts)
    end
  end

  defp attempt_fetch(cache, key, markers, ttl_ms, fallback, attempt \\ 1) do
    case cache_call(:fetch, [cache, key, fallback]) do
      {:ok, value} ->
        verify(cache, key, markers, ttl_ms, fallback, value, :hit, attempt)

      {:commit, value} ->
        verify(cache, key, markers, ttl_ms, fallback, value, :miss, attempt)

      {:ignore, {:cache, reason}} ->
        {:cache_error, reason}

      {:ignore, {:error, reason}} ->
        {:store_error, reason}

      {:ignore, {:raised, kind, reason, stacktrace}} ->
        {:raised, kind, reason, stacktrace}

      {:error, reason} ->
        {:cache_error, reason}
    end
  end

  defp verify(cache, key, markers, ttl_ms, fallback, value, outcome, attempt) do
    case marker_state(cache, markers, value) do
      :ok -> {:ok, result(value), outcome}
      :mismatch -> stale(cache, key, markers, ttl_ms, fallback, attempt)
      {:error, reason} -> {:cache_error, reason}
    end
  end

  defp stale(cache, key, markers, ttl_ms, fallback, 1) do
    case cache_call(:del, [cache, key]) do
      {:ok, _} -> attempt_fetch(cache, key, markers, ttl_ms, fallback, 2)
      {:error, reason} -> {:cache_error, reason}
    end
  end

  defp stale(_cache, _key, _markers, _ttl_ms, _fallback, 2), do: {:direct}

  defp marker_state(cache, {epoch_key, gen_key}, {epoch, gen, _value}) do
    case marker_values(cache, epoch_key, gen_key) do
      {:ok, {^epoch, ^gen}} -> :ok
      {:ok, _values} -> :mismatch
      {:error, reason} -> {:error, reason}
    end
  end

  defp marker_state(_cache, _markers, _value), do: :mismatch

  defp marker_values(cache, epoch_key, gen_key) do
    with {:ok, current_epoch} <- cache_call(:get, [cache, epoch_key]),
         {:ok, current_gen} <- cache_call(:get, [cache, gen_key]),
         do: {:ok, {current_epoch, current_gen}}
  end

  defp result({_epoch, _gen, value}), do: value

  defp read(ctx) do
    case ensure_markers(ctx, ctx.ttl_ms * 2) do
      {:ok, {epoch, gen}} -> fetch_store(epoch, gen, ctx)
      {:error, reason} -> {:ignore, {:cache, reason}}
    end
  catch
    kind, reason -> {:ignore, {:raised, kind, reason, __STACKTRACE__}}
  end

  defp ensure_markers(ctx, ttl_ms) do
    with {:ok, epoch} <- ensure_marker(ctx.cache, elem(ctx.markers, 0), ttl_ms),
         {:ok, gen} <- ensure_marker(ctx.cache, elem(ctx.markers, 1), ttl_ms),
         do: {:ok, {epoch, gen}}
  end

  defp fetch_store(epoch, gen, ctx) do
    in_caller_env(ctx.otel, ctx.metadata, fn ->
      case ctx.store.get(ctx.id, ctx.version, ctx.context, ctx.opts) do
        {:ok, _value} = result -> {:commit, {epoch, gen, result}, expire: ctx.ttl_ms}
        {:error, reason} -> {:ignore, {:error, reason}}
      end
    end)
  end

  defp ensure_marker(cache, key, ttl_ms) do
    case cache_call(:get, [cache, key]) do
      {:ok, nil} -> put_marker(cache, key, make_ref(), ttl_ms)
      {:ok, token} -> put_marker(cache, key, token, ttl_ms)
      {:error, reason} -> {:error, reason}
    end
  end

  defp put_marker(cache, key, token, ttl_ms) do
    case cache_call(:put, [cache, key, token, [expire: ttl_ms]]) do
      {:ok, _} -> {:ok, token}
      {:error, reason} -> {:error, reason}
    end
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

  defp cache_call(fun, args) do
    if Code.ensure_loaded?(Core.Cache.ReadRepo.Cache) do
      try do
        # Модуля адаптера нет, когда библиотека собрана без Cachex: прямой вызов дал бы
        # предупреждение компилятора у потребителя без клиента.
        # credo:disable-for-next-line Credo.Check.Refactor.Apply
        apply(Core.Cache.ReadRepo.Cache, fun, args)
      catch
        :exit, reason -> {:error, {:exit, reason}}
      end
    else
      {:error, :unavailable}
    end
  end

  defp scope_value(nil, _context, _opts), do: nil

  defp scope_value({module, fun}, context, opts),
    do: {:scope, apply(module, fun, [context, opts])}

  defp key(facade, id, nil), do: {facade, id}
  defp key(facade, id, {:scope, scope}), do: {facade, id, scope}

  defp markers(facade, id), do: {epoch_key(facade), gen_key(facade, id)}

  defp epoch_key(facade), do: {:epoch, facade}

  defp gen_key(facade, id), do: {:gen, facade, id}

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
