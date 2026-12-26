defmodule ProjectApp do
  @moduledoc """
  Композиционный корень runnable reference профилей `app-crud`, `app-es` и `app-integration`.

  Контексты перечисляет `contexts/0`; дерево процессов и метрики собирают
  `ProjectApp.Application`, `ProjectApp.PromEx` и `ProjectApp.Release`.
  """

  @doc "Объявления контекстов приложения в порядке зависимостей."
  @spec contexts() :: [module()]

  def contexts, do: [Project.Domain.Inventory.Supervision, Project.Domain.Orders.Supervision]

  @doc "Реестр пространств разрешений: склейка `authz_ns/0` оглавлений контекстов."
  @spec authz_ns() :: [{atom(), {String.t(), [atom()]}}]

  def authz_ns do
    Enum.flat_map([Project.Domain.Inventory, Project.Domain.Orders], fn context -> context.authz_ns() end)
  end
end
