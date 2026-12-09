defmodule Project.Infra do
  @moduledoc "Граница-сток: инфраструктура, которой домен не нужен."

  use Boundary,
    deps: [],
    exports: [DAO]
end
