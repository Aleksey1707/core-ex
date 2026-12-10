defmodule Core.CacheInvalidatorFixture do
  @moduledoc """
  Инвалидаторы кеша для тестов: топики-модули с обеими политиками, подмножество событий,
  строковый топик, своя функция id и управляемый фасад для отказа кеша.
  """

  defmodule FailingCache do
    @moduledoc """
    Фасад с управляемыми ответами `invalidate/1` и `invalidate_all/0`.

    Обработчик получает `{:invalidate, id}` или `:invalidate_all` и возвращает
    `Core.Result.unit()`; без обработчика — `:ok`.
    """

    @handler_key {__MODULE__, :handler}

    @doc "Имя процесса кеша."
    @spec cache() :: atom()

    def cache, do: __MODULE__.Cache

    @doc "Метка кеша для telemetry."
    @spec cache_name() :: String.t()

    def cache_name, do: inspect(cache())

    @doc "Ответ на сброс id."
    @spec invalidate(term()) :: Core.Result.unit()

    def invalidate(id), do: call({:invalidate, id})

    @doc "Ответ на полный сброс."
    @spec invalidate_all() :: Core.Result.unit()

    def invalidate_all, do: call(:invalidate_all)

    @doc "Задать обработчик."
    @spec put_handler((term() -> Core.Result.unit())) :: :ok

    def put_handler(handler) when is_function(handler, 1), do: :persistent_term.put(@handler_key, handler)

    @doc "Снять обработчик."
    @spec delete_handler() :: :ok

    def delete_handler, do: :persistent_term.erase(@handler_key)

    # ---

    defp call(call) do
      case :persistent_term.get(@handler_key, nil) do
        nil -> :ok
        handler -> handler.(call)
      end
    end
  end

  defmodule BadCodec do
    @moduledoc "Кодек с чужим тегом — для проверки подмножества на сборке."

    @doc false
    @spec types() :: MapSet.t(String.t())

    def types, do: MapSet.new(["account.renamed"])

    @doc false
    @spec __es_upcasts__() :: %{optional(String.t()) => String.t()}

    def __es_upcasts__, do: %{}

    @doc false
    @spec foreign() :: [String.t()]

    def foreign, do: ["nope.tag"]
  end

  defmodule CustomID do
    @moduledoc "Своя функция разбора id из заголовка."

    @doc false
    @spec parse(term()) :: {:ok, term()} | :error

    def parse(raw) when is_binary(raw), do: {:ok, {:custom, raw}}
    def parse(_raw), do: :error
  end

  defmodule ByID do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [{Core.EsFixture.Account.Outbox, policy: :id}]
  end

  defmodule All do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [{Core.EsFixture.Account.Outbox, policy: :all}]
  end

  defmodule Skipping do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      on_invalid_id: :skip,
      topics: [{Core.EsFixture.Account.Outbox, policy: :id}]
  end

  defmodule Subset do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [
        {Core.EsFixture.Account.Outbox, policy: :id, events: {Core.EsFixture.Account.Event.Codec, :types}}
      ]
  end

  defmodule TwoTopics do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [
        {Core.EsFixture.Account.Outbox, policy: :id},
        {Core.EsFixture.Itinerary.Outbox, policy: :all}
      ]
  end

  defmodule StringTopic do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [
        {"accounts", policy: :id, id: :string, events: {Core.EsFixture.Account.Event.Codec, :types}}
      ]
  end

  defmodule StringByFunction do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [
        {"accounts",
         policy: :id,
         id: {Core.CacheInvalidatorFixture.CustomID, :parse},
         events: {Core.EsFixture.Account.Event.Codec, :types}}
      ]
  end

  defmodule Failing do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheInvalidatorFixture.FailingCache,
      topics: [{Core.EsFixture.Account.Outbox, policy: :id}]
  end

  defmodule Overridden do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      topics: [{Core.EsFixture.Account.Outbox, policy: :id}]

    def topics, do: [{"override", [policy: :all]}]

    def on_message(_message, _data, _context), do: {:skip, :overridden}
  end
end
