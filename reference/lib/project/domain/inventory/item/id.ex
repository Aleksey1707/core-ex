defmodule Project.Domain.Inventory.Item.ID do
  @moduledoc "Идентификатор позиции склада."

  use Core.Prim.UUID,
    name: "Позиция",
    version: 7
end
