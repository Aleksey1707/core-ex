defmodule Project.Domain.Orders.OrderTest do
  @moduledoc "Сценарий `app-es`: решение и свёртка event-sourced агрегата без БД."

  use ExUnit.Case,
    async: true

  import Core.Es.Aggregate.Test, only: [given: 3]

  alias Core.Error
  alias Core.Es
  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Cmd
  alias Project.Domain.Orders.Order.Event
  alias Project.Domain.Orders.Values.ActorID

  setup do
    %{id: Order.ID.new(), by: ActorID.new(), at: Es.Event.At.now!()}
  end

  test "Place заводит заказ событием Placed", %{id: id, by: by, at: at} do
    item = Order.Item.new!("Виджет")
    command = %Cmd.Place{item: item, by: by, at: at}

    assert {:ok, [{Event.Placed, %Event.Placed.Payload{item: %Order.Item{}}}]} =
             Order.decide(command, %Order{id: id})

    state = given(%Order{id: id}, [Event.Placed.draft(Event.Placed.Payload.new(item))], by: by, at: at)

    assert %Order{id: ^id, item: %Order.Item{}, status: :placed, version: %Version{value: 1}} = state
    assert Order.Item.value(state.item) == "Виджет"
  end

  test "повторный Place — доменная ошибка already_exists", %{id: id, by: by, at: at} do
    item = Order.Item.new!("Виджет")
    state = given(%Order{id: id}, [Event.Placed.draft(Event.Placed.Payload.new(item))], by: by, at: at)

    assert {:error, %Error{kind: :domain, ns: :orders, code: :already_exists}} =
             Order.decide(%Cmd.Place{item: item, by: by, at: at}, state)
  end
end
