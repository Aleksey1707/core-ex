defmodule Project.Domain.Orders.Order.Projection do
  @moduledoc """
  Read-модель заказов `order_list`: одна строка на поток заказа.

  `project/1` пишет только свою таблицу и только через DAO — внешних эффектов у проекции нет,
  историю можно прогнать заново.
  """

  alias Core.Config
  alias Core.Version
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Order.ReadRepo.Pg.Schema

  use Core.Es.Projection,
    name: "order_list",
    events: [Event.Placed]

  @impl true
  def project(%Event.Placed{payload: %Event.Placed.Payload{item: item}} = event) do
    codec = Config.codec()

    row = %{
      id: codec.dump(event.aggregate_id),
      version: Version.value(event.aggregate_version),
      item: codec.dump(item),
      status: "placed"
    }

    {1, nil} =
      Config.dao().insert_all(Schema, [row],
        on_conflict: {:replace, [:version, :item, :status]},
        conflict_target: [:id]
      )

    :ok
  end

  @impl true
  def clear do
    {_count, nil} = Config.dao().delete_all(Schema)
    :ok
  end
end
