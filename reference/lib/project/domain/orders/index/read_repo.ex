defmodule Project.Domain.Orders.Index.ReadRepo do
  @moduledoc "Read-репозиторий индекса заказа: строка проекции `order_index`."

  use Core.Repo,
    only: :read,
    view: Project.Domain.Orders.Index.View,
    id: Project.Domain.Orders.Order.ID
end
