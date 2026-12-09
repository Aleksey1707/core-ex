defmodule Project.Domain.Inventory.Item.Name do
  @moduledoc "Название позиции склада."

  use Core.Prim.String,
    name: "Название позиции",
    min_len: 1,
    max_len: 120
end
