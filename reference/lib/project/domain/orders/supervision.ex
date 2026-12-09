defmodule Project.Domain.Orders.Supervision do
  @moduledoc "Объявления контекста заказов для корня приложения."

  alias Project.Domain.Orders.Order

  @doc "Модули проекций."
  @spec projections() :: [module()]

  def projections, do: [Order.Projection]

  @doc "Модули процессов агрегатов."
  @spec processes() :: [module()]

  def processes, do: [Order.Process]

  @doc "Корни компонентов контекста в порядке старта."
  @spec children() :: [Supervisor.child_spec() | module() | {module(), term()}]

  def children, do: Order.Reaction.Supervisor.children()

  @doc "Процессы контекста под наблюдением: процесс агрегата и дерево реакции."
  @spec watch_list() :: [%{component: String.t(), name: GenServer.name()}]

  def watch_list, do: Order.Process.watch_list(process_opts()) ++ Order.Reaction.Supervisor.watch_list()

  # ---

  defp process_opts, do: :project_app |> Application.get_env(Order.Process, []) |> Keyword.put_new(:enabled, false)
end
