defmodule ProjectIngest.Dlq.SupervisorTest do
  @moduledoc """
  Postgres DLQ входа: отклонённая запись источника становится строкой `mq_dlq`, возврат идёт
  release-задачей, а перечитывание — тем же обработчиком в отдельном подписчике.

  Таблица и процессы — настоящие; дерево DLQ поднято приложением, цикл гоняется явным
  `run_once/1`, поэтому тест `async: false`.
  """

  use ProjectTest.DataCase,
    async: false

  alias Core.Error
  alias Core.Mq
  alias Core.Mq.Dlq
  alias Core.PubSub.MqSubscriberReliable
  alias Project.Domain.Orders.Order
  alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
  alias ProjectIngest.Source.Parser
  alias ProjectIngest.Source.Subscriber
  alias ProjectIngest.Source.Supervisor, as: IngestSupervisor
  alias ProjectTest.SourceReader

  @dlq_pending_event [:prom_ex, :plugin, :mq, :dlq_reader, :pending]

  setup do
    :ok = clear_dlq()
    :ok = SourceReader.clear(IngestSupervisor.reader_name())

    on_exit(fn ->
      clear_dlq()
      SourceReader.clear(IngestSupervisor.reader_name())
    end)

    :ok
  end

  test "отклонённая запись — dead с причиной и позицией; возврат и повторный отказ — та же обработка" do
    body = ~s({"order_id": "not-a-uuid", "item": "Виджет"})
    message = message(body, 2, 41)

    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :invalid_record} = error} =
             Parser.from_message(message)

    :ok = SourceReader.push(IngestSupervisor.reader_name(), message)
    assert :dlq = source_once()

    assert [dead] = dlq_rows()
    assert dead.status == "dead"
    assert dead.reason == "rejected"
    assert dead.error == Error.format_chain(error)
    assert {dead.source_partition, dead.source_offset} == {2, 41}
    assert dead.body == body
    assert dead.attempts == 1

    :ok = ProjectApp.Release.dlq_requeue({:topic, topic()})

    assert [%{status: "requeued"}] = dlq_rows()

    assert :dlq = dlq_once()

    assert [processed, rejected] = dlq_rows()
    assert processed.status == "processed"
    assert rejected.status == "dead"
    assert rejected.reason == "rejected"
    assert {rejected.source_partition, rejected.source_offset} == {2, 41}
  end

  test "успешный возврат: валидная запись из mq_dlq создаёт заказ и становится processed" do
    id = Order.ID.new()
    message = message(record(id, "Виджет"), 1, 7, %{"x-dlq-reason" => "rejected"})

    :ok = Dlq.Writer.put(IngestSupervisor.dlq_writer_name(), message)

    assert [%{status: "dead", reason: "rejected", id: row_id}] = dlq_rows()

    :ok = ProjectApp.Release.dlq_requeue([row_id])

    assert :processed = dlq_once()

    assert [%{status: "processed"}] = dlq_rows()
    assert [%Order.Event.Placed{}] = Core.Es.Store.Test.events!(Order.Event.Codec, id)
  end

  test "gauge dlq_reader_pending публикуется для читателя дерева перечитывания" do
    readers = ProjectApp.PromEx.Mq.dlq_readers()

    assert readers != []
    assert readers == DlqSupervisor.dlq_readers()

    assert [%{component: "mq_reader:ingest-dlq:" <> _, name: reader}] = readers
    assert reader == DlqSupervisor.reader_name()

    handler = "dlq-reader-gauge-#{System.unique_integer([:positive])}"
    test_pid = self()

    :ok = :telemetry.attach(handler, @dlq_pending_event, &__MODULE__.handle_dlq_pending/4, test_pid)

    on_exit(fn -> :telemetry.detach(handler) end)

    :ok = Core.Mq.PromEx.execute_dlq_reader_metrics({ProjectApp.PromEx.Mq, :dlq_readers, []})

    assert_receive {:dlq_pending, %{value: 0}, %{component: component, topic: "ingest.orders"}}, 1_000
    assert component == "mq_reader:ingest-dlq:ingest.orders"
  end

  @doc false
  @spec handle_dlq_pending([atom()], map(), map(), pid()) :: :ok

  def handle_dlq_pending(_event, measurements, metadata, pid) do
    send(pid, {:dlq_pending, measurements, metadata})
  end

  # ---

  defp source_once, do: MqSubscriberReliable.run_once(Subscriber.opts()[:name])

  defp dlq_once, do: MqSubscriberReliable.run_once(DlqSupervisor.subscriber_name())

  defp topic, do: Mq.Topic.new!(Subscriber.topic())

  defp message(body, partition, offset), do: message(body, partition, offset, %{})

  defp message(body, partition, offset, headers) do
    position = %Mq.Position{partition: partition, offset: offset}
    {:ok, message} = Mq.Message.new(topic(), headers, body, nil, position)
    message
  end

  defp record(id, item), do: Jason.encode!(%{"order_id" => Core.Prim.unwrap(id), "item" => item})

  defp clear_dlq do
    %{num_rows: _rows} =
      DAO.query!("DELETE FROM mq_dlq WHERE subscriber_name = $1", [subscriber()])

    :ok
  end

  defp dlq_rows do
    %{rows: rows} =
      DAO.query!(
        "SELECT id, status, reason, error, source_partition, source_offset, " <>
          "convert_from(body, 'UTF8'), attempts FROM mq_dlq WHERE subscriber_name = $1 ORDER BY id",
        [subscriber()]
      )

    Enum.map(rows, fn [id, status, reason, error, partition, offset, body, attempts] ->
      %{
        id: id,
        status: status,
        reason: reason,
        error: error,
        source_partition: partition,
        source_offset: offset,
        body: body,
        attempts: attempts
      }
    end)
  end

  defp subscriber, do: Core.Mq.SubscriberName.value(Subscriber.subscriber_name())
end
