defmodule Project.Domain.Orders.Order.Status do
  @moduledoc """
  Статус заказа

  | Значение | Описание |
  |---|---|
  | `:placed` | заказ оформлен |
  | `:shipped` | заказ отгружен |
  """

  use Core.Enum,
    name: "Статус заказа",
    values: ~w(placed shipped)a
end
