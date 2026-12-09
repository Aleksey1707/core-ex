defmodule Project.Domain.Orders.Order.EventCompatTest do
  @moduledoc "Golden-фикстура события заказа против текущего кодека."

  use Core.Es.EventCompatCase,
    aggregate: Project.Domain.Orders.Order,
    async: true
end
