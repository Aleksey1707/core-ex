defmodule ProjectApp do
  @moduledoc """
  Композиционный корень runnable reference профилей `app-crud`, `app-es` и `app-integration`.

  Контексты перечисляет `contexts/0`; дерево процессов и метрики собирают
  `ProjectApp.Application`, `ProjectApp.PromEx` и `ProjectApp.Release`.
  """

  use Boundary,
    deps: [
      Project.Authz,
      Project.Domain.Inventory,
      Project.Domain.Orders,
      Project.Infra,
      ProjectIngest
    ]

  @doc "Объявления контекстов приложения в порядке зависимостей."
  @spec contexts() :: [module()]

  def contexts, do: [Project.Domain.Inventory.Supervision, Project.Domain.Orders.Supervision]
end
