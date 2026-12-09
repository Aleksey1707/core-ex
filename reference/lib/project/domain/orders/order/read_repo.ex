defmodule Project.Domain.Orders.Order.ReadRepo do
  @moduledoc "Read-репозиторий заказа: строка проекции `order_list`."

  use Core.Repo,
    only: :read,
    view: Project.Domain.Orders.Order.View,
    id: Project.Domain.Orders.Order.ID
end
