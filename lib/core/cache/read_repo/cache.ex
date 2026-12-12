defmodule Core.Cache.ReadRepo.Cache do
  @moduledoc false

  # Стабильная точка входа Runtime: адаптер `Core.Cache.ReadRepo.Cachex` собран только у
  # потребителя с клиентом `:cachex` (`optional: true`), без него операция отдаёт
  # `{:error, :unavailable}` (`docs/rules/10-architecture.md`). Проверка адаптера — в
  # рантайме: compile-time ветка сузила бы тип результата, и клаузы Runtime в сборке без
  # клиента стали бы недостижимыми (`make compile-no-optional`).
  @doc false
  @spec fetch(atom(), term(), (-> term())) :: {atom(), term()}

  def fetch(cache, key, fallback) when is_atom(cache) and is_function(fallback, 0) do
    with_backend(fn -> Core.Cache.ReadRepo.Cachex.fetch(cache, key, fallback) end)
  end

  @doc false
  @spec get(atom(), term()) :: {atom(), term()}

  def get(cache, key) when is_atom(cache) do
    with_backend(fn -> Core.Cache.ReadRepo.Cachex.get(cache, key) end)
  end

  @doc false
  @spec put(atom(), term(), term(), keyword()) :: {atom(), term()}

  def put(cache, key, value, opts) when is_atom(cache) and is_list(opts) do
    with_backend(fn -> Core.Cache.ReadRepo.Cachex.put(cache, key, value, opts) end)
  end

  @doc false
  @spec del(atom(), term()) :: {atom(), term()}

  def del(cache, key) when is_atom(cache) do
    with_backend(fn -> Core.Cache.ReadRepo.Cachex.del(cache, key) end)
  end

  @doc false
  @spec clear(atom()) :: {atom(), term()}

  def clear(cache) when is_atom(cache) do
    with_backend(fn -> Core.Cache.ReadRepo.Cachex.clear(cache) end)
  end

  # ---

  defp with_backend(call) do
    if Code.ensure_loaded?(Core.Cache.ReadRepo.Cachex),
      do: call.(),
      else: {:error, :unavailable}
  end
end
