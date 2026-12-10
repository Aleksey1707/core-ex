defmodule Project.Domain.Orders.Order.Cmd.ChangeItem do
  @moduledoc "Сменить позицию существующего заказа."

  alias Core.Es
  alias Project.Domain.Orders.ActorID
  alias Project.Domain.Orders.Order

  use Core.Es.Cmd

  use Core.Struct,
    fields: [
      item: [prim: Order.Item],
      at: [prim: Es.Event.At],
      by: [prim: ActorID]
    ]
end
