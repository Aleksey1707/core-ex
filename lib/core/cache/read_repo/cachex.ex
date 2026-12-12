# Cachex объявлен в библиотеке `optional: true`: адаптер компилируется только у потребителя
# с клиентом в `deps`, без клиента модуля нет. Стабильная точка входа —
# `Core.Cache.ReadRepo.Cache`: она отдаёт `{:error, :unavailable}`
# (`docs/rules/10-architecture.md`).
if Code.ensure_loaded?(Cachex) do
  defmodule Core.Cache.ReadRepo.Cachex do
    @moduledoc false

    @doc false
    @spec fetch(atom(), term(), (-> term())) :: {atom(), term()}

    def fetch(cache, key, fallback) when is_atom(cache) and is_function(fallback, 0) do
      guarded(fn -> Cachex.fetch(cache, key, fallback) end)
    end

    @doc false
    @spec get(atom(), term()) :: {atom(), term()}

    def get(cache, key) when is_atom(cache), do: guarded(fn -> Cachex.get(cache, key) end)

    @doc false
    @spec put(atom(), term(), term(), keyword()) :: {atom(), term()}

    def put(cache, key, value, opts) when is_atom(cache) and is_list(opts) do
      guarded(fn -> Cachex.put(cache, key, value, opts) end)
    end

    @doc false
    @spec del(atom(), term()) :: {atom(), term()}

    def del(cache, key) when is_atom(cache), do: guarded(fn -> Cachex.del(cache, key) end)

    @doc false
    @spec clear(atom()) :: {atom(), term()}

    def clear(cache) when is_atom(cache), do: guarded(fn -> Cachex.clear(cache) end)

    # ---

    # Вызов незапущенного кеша приходит `exit`, а не `{:error, _}`: путь чтения не падает,
    # а деградирует в прямой store.
    defp guarded(call) do
      call.()
    catch
      :exit, reason -> {:error, {:exit, reason}}
    end
  end
end
