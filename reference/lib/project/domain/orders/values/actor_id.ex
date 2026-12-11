defmodule Project.Domain.Orders.Values.ActorID do
  @moduledoc "Автор команд заказов: учётной модели у reference нет, значение выдаёт usecase."

  use Core.Prim.UUID,
    name: "Автор команды заказа",
    version: 7
end
