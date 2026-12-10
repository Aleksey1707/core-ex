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
  end
end
