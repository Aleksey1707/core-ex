defmodule Core.CacheInvalidatorAwaitFixture do
  @moduledoc """
  Инвалидатор с ожиданием проекции: топик счёта ждёт `Core.EsFixture.Projection`.

  Таймаут — 100 мс, чтобы отказ ожидания в тесте наступал быстро.
  """

  defmodule Awaiting do
    @moduledoc false

    use Core.Cache.Invalidator,
      cache: Core.CacheReadRepoFixture.Cached,
      await_timeout_ms: 100,
      topics: [
        {Core.EsFixture.Account.Outbox, policy: :id, await: Core.EsFixture.Projection}
      ]
  end
end
