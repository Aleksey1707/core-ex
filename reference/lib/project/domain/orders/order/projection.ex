defmodule Project.Domain.Orders.Order.Projection do
  @moduledoc """
  Read-модель заказов `order_list`: одна строка на поток заказа.

  `project/1` пишет только свою таблицу и только через DAO — внешних эффектов у проекции нет,
  историю можно прогнать заново. Команда ждёт эту проекцию после commit (`wait:`), поэтому её
  read-модель не кешируется.
  """

  alias Core.Config
  alias Core.Version
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Order.ReadRepo.Pg.Schema

  use Core.Es.Projection,
    name: "order_list",
    events: [Event.Placed, Event.ItemChanged]

  @impl true
  def project(%Event.Placed{payload: %Event.Placed.Payload{item: item}} = event),
    do: upsert(event, item, "placed")

  def project(%Event.ItemChanged{payload: %Event.ItemChanged.Payload{item: item}} = event),
    do: upsert(event, item, "placed")

  @impl true
  def clear do
    {_count, nil} = Config.dao().delete_all(Schema)
    :ok
  end

  # ---

  defp upsert(event, item, status) do
    codec = Config.codec()

    row = %{
      id: codec.dump(event.aggregate_id),
      version: Version.value(event.aggregate_version),
      item: codec.dump(item),
      status: status
    }

    {1, nil} =
      Config.dao().insert_all(Schema, [row],
        on_conflict: {:replace, [:version, :item, :status]},
        conflict_target: [:id]
      )

    :ok
  end
end
