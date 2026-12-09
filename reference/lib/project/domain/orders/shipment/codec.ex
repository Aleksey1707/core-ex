defmodule Project.Domain.Orders.Shipment.Codec do
  @moduledoc "Entity-плагин кодека отгрузки: декларативные поля `Core.Struct`."

  use Core.Codec.Plugin,
    types: [Project.Domain.Orders.Shipment]
end
