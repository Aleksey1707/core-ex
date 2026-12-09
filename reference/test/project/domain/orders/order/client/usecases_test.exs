defmodule Project.Domain.Orders.Order.Client.UsecasesTest do
  @moduledoc """
  Сценарий `app-es`: команда → событие и outbox → доставка подписчику → отгрузка → проекция →
  чтение.

  Дерево очереди и подписчиков в тестовом overlay выключено; цепочку гонит дублёр
  `Core.Outbox.Test` тем же списком подписчиков, что у компонента реакции.
  """

  use ProjectTest.DataCase, async: false

  import ProjectTest.Fixtures

  alias Core.Es.Store.Test, as: StoreTest
  alias Core.Outbox.Test, as: OutboxTest
  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Client.Usecases
  alias Project.Domain.Orders.Shipment
  alias Project.Domain.Orders.Shipment.Client.Usecases, as: ShipmentUsecases
  alias Project.Infra.DAO

  test "place → событие/outbox → drain → отгрузка → проекция → чтение" do
    context = ProjectApp.ContextFactory.system()
    id = Order.ID.new()

    assert {:ok, {:projected, ^id, %Version{value: 1}}} =
             Usecases.place(id, order_item("Виджет"), context, wait: 5_000)

    assert [%Order.Event.Placed{aggregate_id: ^id, aggregate_version: %Version{value: 1}, payload: payload}] =
             StoreTest.events!(Order.Event.Codec, id)

    assert Order.Item.value(payload.item) == "Виджет"
    assert outbox_statuses() == ["new"]

    :ok = drain()

    assert {:ok, %Shipment.View{order_id: order_id, item: "Виджет", status: "pending"}} =
             ShipmentUsecases.get_by_order(id, context)

    assert order_id == Core.Prim.unwrap(id)
    assert outbox_statuses() == ["published"]
    assert OutboxTest.dead_letters(self()) == []

    assert :ok = Order.Projection.await(Order, id, 5_000)

    assert {:ok, %Order.View{version: 1, item: "Виджет", status: "placed"}} = Usecases.get(id, context)
  end

  test "wait: :none не ждёт проекцию; прогон пачки дочитывает read-модель" do
    context = ProjectApp.ContextFactory.system()
    id = Order.ID.new()

    assert {:ok, {:accepted, ^id, %Version{value: 1}}} =
             Usecases.place(id, order_item("Гаджет"), context, wait: :none)

    assert :ok = Core.Es.Projection.Test.run_until_idle(Order.Projection)
    assert {:ok, %Order.View{item: "Гаджет"}} = Usecases.get(id, context)
  end

  test "повторная обработка того же события не создаёт вторую отгрузку" do
    context = ProjectApp.ContextFactory.system()
    id = Order.ID.new()

    assert {:ok, {:projected, ^id, _version}} = Usecases.place(id, order_item("Виджет"), context, wait: 5_000)
    :ok = drain()

    [%Order.Event.Placed{} = event] = StoreTest.events!(Order.Event.Codec, id)

    assert :ok = Order.Reaction.Subscriber.on_message(event, nil, context)
    assert shipment_count() == 1
    assert OutboxTest.dead_letters(self()) == []
  end

  # ---

  defp drain do
    OutboxTest.drain(Order.Reaction.Supervisor.subscribers(),
      context_factory: &ProjectApp.ContextFactory.system/0
    )
  end

  defp outbox_statuses do
    %{rows: rows} = DAO.query!("SELECT status FROM outbox WHERE topic = $1 ORDER BY created_at", [Order.Outbox.topic()])
    Enum.map(rows, &hd/1)
  end

  defp shipment_count do
    %{rows: [[count]]} = DAO.query!("SELECT count(*) FROM order_shipments")
    count
  end
end
