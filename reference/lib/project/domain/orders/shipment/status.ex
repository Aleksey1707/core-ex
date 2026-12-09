defmodule Project.Domain.Orders.Shipment.Status do
  @moduledoc """
  Статус отгрузки

  | Значение | Описание |
  |---|---|
  | `:pending` | отгрузка заведена и ждёт отправки |
  | `:shipped` | заказ отправлен |
  """

  use Core.Enum,
    name: "Статус отгрузки",
    values: ~w(pending shipped)a
end
