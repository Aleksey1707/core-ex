defmodule Project.Domain.Orders.Index.Projection do
  @moduledoc """
  Read-модель индекса заказов `order_index`: одна строка на поток заказа.

  Ни одна команда эту проекцию не ждёт: её read-модель кешируется, а инвалидатор кеша сам
  дожидается проекции перед инвалидацией (`Index.ReadRepo.Invalidator`).
  """

  alias Core.Config
  alias Core.Version
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Index.ReadRepo.Pg.Schema

  use Core.Es.Projection,
    name: "order_index",
    events: [Event.Placed, Event.ItemChanged]

  @impl true
  def project(%Event.Placed{payload: %Event.Placed.Payload{item: item}} = event),
    do: upsert(event, item, [:version, :item, :status])

  def project(%Event.ItemChanged{payload: %Event.ItemChanged.Payload{item: item}} = event),
    do: upsert(event, item, [:version, :item])

  @impl true
  def clear do
    {_count, nil} = Config.dao().delete_all(Schema)
    :ok
  end

  # ---

  defp upsert(event, item, replace) do
    codec = Config.codec()

    row = %{
      id: codec.dump(event.aggregate_id),
      version: Version.value(event.aggregate_version),
      item: codec.dump(item),
      status: "placed"
    }

    {1, nil} =
      Config.dao().insert_all(Schema, [row],
        on_conflict: {:replace, replace},
        conflict_target: [:id]
      )

    :ok
  end
end
