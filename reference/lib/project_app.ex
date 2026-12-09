defmodule ProjectApp do
  @moduledoc """
  Композиционный корень runnable reference профилей `app-crud`, `app-es` и `app-integration`.

  Контексты перечисляет `contexts/0`; дерево процессов и метрики собирают
  `ProjectApp.Application`, `ProjectApp.PromEx` и `ProjectApp.Release`.
  """

  use Boundary,
    deps: [
      Project.Authz,
      Project.ContextFactory,
      Project.Domain.Inventory,
      Project.Domain.Orders,
      Project.Infra,
      ProjectIngest
    ]

  @doc "Объявления контекстов приложения в порядке зависимостей."
  @spec contexts() :: [module()]

  def contexts, do: [Project.Domain.Inventory.Supervision, Project.Domain.Orders.Supervision]

  @doc "Реестр пространств разрешений: склейка `authz_namespaces/0` оглавлений контекстов."
  @spec authz_namespaces() :: [{atom(), {String.t(), [atom()]}}]

  def authz_namespaces do
    Enum.flat_map([Project.Domain.Inventory, Project.Domain.Orders], fn context -> context.authz_namespaces() end)
  end
end
