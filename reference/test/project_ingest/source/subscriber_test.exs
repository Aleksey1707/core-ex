defmodule ProjectIngest.Source.SubscriberTest do
  @moduledoc """
  Внешняя запись проходит fake-читателя, разбор и usecase заказов; отказ разбора остаётся отказом
  входа и не подменяется доменной ошибкой агрегата.

  Дерево источника поднято приложением (`enabled: true` тестового overlay), сообщение читается
  явным `run_once/1`: очередь fake-читателя — состояние одного процесса, поэтому тест `async: false`.
  """

  use ProjectTest.DataCase,
    async: false

  alias Core.Error
  alias Core.Mq
  alias Core.Prim
  alias Core.PubSub.MqSubscriberReliable
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Client.Usecases
  alias ProjectIngest.Source.Parser
  alias ProjectIngest.Source.Subscriber
  alias ProjectIngest.Source.Supervisor
  alias Project.Infra.DAO
  alias ProjectTest.SourceReader

  setup do
    :ok = SourceReader.clear(Supervisor.reader_name())
    on_exit(fn -> SourceReader.clear(Supervisor.reader_name()) end)
    :ok
  end

  test "внешняя запись создаёт заказ через usecase контекста" do
    context = Project.ContextFactory.system()
    id = Order.ID.new()

    :ok = push(message(record(id, "Виджет")))
    assert :processed = run_once()

    assert [%Order.Event.Placed{payload: payload}] = Core.Es.Store.Test.events!(Order.Event.Codec, id)
    assert Order.Item.value(payload.item) == "Виджет"
    assert outbox_statuses() == ["new"]

    assert :ok = Order.Projection.await(Order, id, 5_000)
    assert {:ok, %Order.View{item: "Виджет", status: "placed"}} = Usecases.get(id, context)
  end

  test "повторная запись того же заказа — :skip, второго события нет" do
    id = Order.ID.new()

    :ok = push(message(record(id, "Виджет")))
    assert :processed = run_once()
    :ok = push(message(record(id, "Виджет")))
    assert :processed = run_once()

    assert length(Core.Es.Store.Test.events!(Order.Event.Codec, id)) == 1
  end

  test "невалидная запись — отказ :ingest уходит в DLQ, а не становится ошибкой агрегата" do
    body = Jason.encode!(%{"order_id" => "not-a-uuid", "item" => "Виджет"})
    message = message(body)

    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :invalid_record} = error} =
             Parser.from_message(message)

    :ok = push(message)
    assert :dlq = run_once()
    assert es_event_count() == 0
    assert outbox_statuses() == []

    assert [dead] = dlq_rows()
    assert dead.status == "dead"
    assert dead.reason == "rejected"
    assert dead.error == Error.format_chain(error)
    assert :idle = run_once()
  end

  # ---

  defp push(%Mq.Message{} = message), do: SourceReader.push(Supervisor.reader_name(), message)

  defp run_once, do: MqSubscriberReliable.run_once(Subscriber.opts()[:name])

  defp record(id, item) do
    Jason.encode!(%{"order_id" => Prim.unwrap(id), "item" => item})
  end

  defp message(body) do
    topic = Mq.Topic.new!(Subscriber.topic())
    {:ok, message} = Mq.Message.new(topic, %{}, body)
    message
  end

  defp es_event_count do
    %{rows: [[count]]} = DAO.query!("SELECT count(*) FROM es_events")
    count
  end

  defp outbox_statuses do
    %{rows: rows} = DAO.query!("SELECT status FROM outbox ORDER BY created_at")
    Enum.map(rows, &hd/1)
  end

  defp dlq_rows do
    %{rows: rows} =
      DAO.query!(
        "SELECT status, reason, error FROM mq_dlq WHERE subscriber_name = $1 ORDER BY id",
        [Core.Mq.SubscriberName.value(Subscriber.subscriber_name())]
      )

    Enum.map(rows, fn [status, reason, error] -> %{status: status, reason: reason, error: error} end)
  end
end
