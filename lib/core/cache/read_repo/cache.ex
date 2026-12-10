# Кеш read-модели: `:cachex` объявлен в библиотеке `optional: true`, поэтому адаптер
# собирается только у потребителя с клиентом в `deps` (`docs/rules/10-architecture.md`).
if Code.ensure_loaded?(Cachex) do
  defmodule Core.Cache.ReadRepo.Cache do
    @moduledoc false

    @doc false
    @spec fetch(atom(), term(), (-> term())) :: {atom(), term()}

    def fetch(cache, key, fallback) when is_atom(cache) and is_function(fallback, 0) do
      Cachex.fetch(cache, key, fallback)
    end

    @doc false
    @spec get(atom(), term()) :: {atom(), term()}

    def get(cache, key) when is_atom(cache), do: Cachex.get(cache, key)

    @doc false
    @spec put(atom(), term(), term(), keyword()) :: {atom(), term()}

    def put(cache, key, value, opts) when is_atom(cache) and is_list(opts) do
      Cachex.put(cache, key, value, opts)
    end

    @doc false
    @spec del(atom(), term()) :: {atom(), term()}

    def del(cache, key) when is_atom(cache), do: Cachex.del(cache, key)

    @doc false
    @spec clear(atom()) :: {atom(), term()}

    def clear(cache) when is_atom(cache), do: Cachex.clear(cache)
  end
end
