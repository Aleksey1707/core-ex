defmodule Project.Domain.Orders.Order.Cmd do
  @moduledoc "Команды заказа."

  alias Project.Domain.Orders.Order.Cmd.Place

  @type t :: Place.t()
end
