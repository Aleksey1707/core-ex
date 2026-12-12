defmodule Core.CacheReadRepoFixture do
  @moduledoc """
  Фикстура фасада кеша: read-behaviour, управляемый дублёр store и готовый `<ReadRepo>.Cached`.

  Ответ store задаёт тест через `Store.put_handler/1`: обработчик получает операцию и аргументы,
  отвечает результатом и сам решает, позвать ли `send/2` в процесс теста. Так проверяются
  исходы, число чтений store и подмена `store:` без процесса-посредника.
  """

  defmodule View do
    @moduledoc false

    defstruct ~w(id name)a

    @type t :: %__MODULE__{}
  end

  defmodule ReadRepo do
    @moduledoc false

    use Core.Repo,
      only: [:get, :get!, :list]
  end

  defmodule Store do
    @moduledoc false

    @behaviour Core.CacheReadRepoFixture.ReadRepo

    @handler_key {__MODULE__, :handler}

    @impl true
    def get(id, version, context, opts), do: handle(:get, [id, version, context, opts])

    @impl true
    def get!(id, version, context, opts \\ []) do
      case get(id, version, context, opts) do
        {:ok, value} -> value
        {:error, _reason} = error -> Core.Result.unwrap!(error)
      end
    end

    @impl true
    def list(context, opts), do: handle(:list, [context, opts])

    @doc "Задать обработчик вызовов store — `fun.(op, args)`."
    @spec put_handler((atom(), [term()] -> term())) :: :ok

    def put_handler(handler) when is_function(handler, 2), do: :persistent_term.put(@handler_key, handler)

    @doc "Снять обработчик; зовётся в `on_exit` теста."
    @spec delete_handler() :: :ok

    def delete_handler, do: :persistent_term.erase(@handler_key)

    # ---

    defp handle(op, args) do
      case :persistent_term.get(@handler_key, nil) do
        nil -> raise "store fixture: обработчик не задан"
        handler -> handler.(op, args)
      end
    end
  end

  defmodule AltStore do
    @moduledoc false

    @doc false
    @spec get(term(), term(), term(), keyword()) :: Core.Result.t()

    def get(_id, _version, _context, _opts), do: raise("store из конфига не должен вызываться")
  end

  defmodule Scope do
    @moduledoc false

    @doc false
    @spec scope(Core.Context.t(), keyword()) :: term()

    def scope(context, opts), do: {Core.Context.find(context, :tenant), Keyword.get(opts, :timeout)}
  end

  defmodule Cached do
    @moduledoc false

    use Core.Cache.ReadRepo,
      behaviour: Core.CacheReadRepoFixture.ReadRepo
  end

  defmodule CachedScoped do
    @moduledoc false

    use Core.Cache.ReadRepo,
      behaviour: Core.CacheReadRepoFixture.ReadRepo,
      scope: {Core.CacheReadRepoFixture.Scope, :scope}
  end
end
