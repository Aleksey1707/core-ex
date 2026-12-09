defmodule Project.Domain.Inventory.Supervision do
  @moduledoc "Объявления контекста для корня: у профиля `app-crud` компонентов нет."

  @doc "Модули проекций."
  @spec projections() :: [module()]

  def projections, do: []

  @doc "Модули процессов агрегатов."
  @spec processes() :: [module()]

  def processes, do: []

  @doc "Корни компонентов контекста в порядке старта."
  @spec children() :: [Supervisor.child_spec() | module() | {module(), term()}]

  def children, do: []

  @doc "Процессы компонентов под наблюдением."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: []
end
