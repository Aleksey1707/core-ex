defmodule Consumer.Domain.Sales.Account.Names.View do
  @moduledoc "Узкое представление счёта для подписей: только id и имя."

  alias Consumer.Domain.Sales.Account

  use Core.View,
    fields: [
      id: [prim: Account.ID],
      name: [prim: Account.Name, optional: true]
    ]
end
