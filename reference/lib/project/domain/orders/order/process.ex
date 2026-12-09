defmodule Project.Domain.Orders.Order.Process do
  @moduledoc """
  Процесс заказа: сериализует команды одного потока на ноде.

  В `check`/`test` дерево выключено (`enabled: false`), и `execute/6` исполняет команду в
  вызывающем процессе; отметку старта всё равно ставит элемент дерева — без него `execute`
  не работает.
  """

  use Core.Es.Aggregate.Process,
    repo: Project.Domain.Orders.Order.Repo
end
