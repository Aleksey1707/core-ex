defmodule Project.Domain.Inventory.Item.Codec do
  @moduledoc "Entity-плагин кодека позиции: декларативные поля `Core.Struct`."

  use Core.Codec.Plugin,
    types: [Project.Domain.Inventory.Item]
end
