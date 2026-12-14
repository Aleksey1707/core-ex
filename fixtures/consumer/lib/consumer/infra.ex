defmodule Consumer.Infra do
  @moduledoc "Граница-сток: модули без зависимостей на домен — `DAO`, namespace UUIDv5 и PromEx."

  use Boundary,
    deps: [],
    exports: [DAO, StreamID, PromEx]
end
