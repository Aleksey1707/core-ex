defmodule Core.Mq.PromExTest do
  use ExUnit.Case,
    async: false

  import ExUnit.CaptureLog

  alias Core.Mq.PromEx

  defmodule StubReader do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts[:info], name: opts[:name])
    def init(info), do: {:ok, info}
    def info(pid), do: GenServer.call(pid, :info)
    def handle_call(:info, _from, info), do: {:reply, info, info}
  end

  defmodule CrashingReader do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, :ok, name: opts[:name])
    def init(:ok), do: {:ok, :ok}
    def snapshot(pid), do: GenServer.call(pid, :snapshot)
    def handle_call(:snapshot, _from, _state), do: exit(:down)
  end

  defmodule SnapshotReader do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts[:snapshot], name: opts[:name])
    def init(snapshot), do: {:ok, snapshot}
    def snapshot(pid), do: GenServer.call(pid, :snapshot)
    def handle_call(:snapshot, _from, snapshot), do: {:reply, snapshot, snapshot}
  end

  defmodule LegacyReader do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts[:state], name: opts[:name])
    def init(state), do: {:ok, state}
    def metrics(pid), do: GenServer.call(pid, :metrics)
    def info(pid), do: GenServer.call(pid, :info)
    def handle_call(:metrics, _from, state), do: {:reply, state.metrics, state}
    def handle_call(:info, _from, state), do: {:reply, state.info, state}
  end

  defmodule BareReader do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, :ok, name: opts[:name])
    def init(:ok), do: {:ok, :ok}
  end

  @readers {__MODULE__, :readers, []}

  @doc false
  def readers, do: [%{component: "orders", name: :missing_reader}]

  @doc false
  def twins, do: [%{component: "orders", name: :mq_promex_first}, %{component: "orders", name: :mq_promex_second}]

  test "event_metrics и polling_metrics непусты" do
    opts = [otp_app: :core, poll_rate: 5_000, stream_readers: @readers]

    assert [%{metrics: event_metrics}] = List.wrap(PromEx.event_metrics(opts))
    assert event_metrics != []

    names =
      event_metrics
      |> Enum.map(&Enum.join(&1.name, "."))

    assert Enum.any?(names, &String.contains?(&1, "mq.publish"))
    assert Enum.any?(names, &String.contains?(&1, "mq.deliver.entries"))
    assert Enum.any?(names, &String.contains?(&1, "mq.decode_drop"))
    assert Enum.any?(names, &String.contains?(&1, "mq.subscriber.cycles"))
    assert "core.prom_ex.mq.collect.errors.total" in names

    dlq = Enum.find(event_metrics, &(&1.name == [:core, :prom_ex, :mq, :subscriber, :dlq, :total]))
    assert dlq.tags == [:topic, :dlq_topic, :reason]

    assert dlq.tag_values.(%{topic: "t", dlq_topic: "t.dlq", reason: :rejected}) == %{
             topic: "t",
             dlq_topic: "t.dlq",
             reason: "rejected"
           }

    assert [%{metrics: poll_metrics, poll_rate: 5_000}] =
             List.wrap(PromEx.polling_metrics(opts))

    poll_names =
      poll_metrics
      |> Enum.map(&Enum.join(&1.name, "."))

    assert Enum.any?(poll_names, &String.contains?(&1, "mq.reader.buffer_len"))
    assert Enum.any?(poll_names, &String.contains?(&1, "mq.reader.chunk_remaining"))
    assert Enum.any?(poll_names, &String.contains?(&1, "mq.reader.pending"))
  end

  test "без stream_readers polling-группа не строится" do
    assert [] = PromEx.polling_metrics(otp_app: :core)
  end

  test "execute_reader_metrics no-op без живого reader" do
    handler_id = "mq-promex-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler_id,
        [:prom_ex, :plugin, :mq, :reader, :buffer_len],
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert :ok = PromEx.execute_reader_metrics(@readers)
    refute_received {:telemetry, [:prom_ex, :plugin, :mq, :reader, :buffer_len], _, _}
  end

  test "повтор component и topic: subscribed — минимум, buffer_len — сумма, error в лог" do
    on_exit(&reset_labels/0)

    snapshot = %{reader_snapshot() | buffer_len: 2, chunk_remaining: 1}

    start_supervised!(%{
      id: :first,
      start: {SnapshotReader, :start_link, [[name: :mq_promex_first, snapshot: snapshot]]}
    })

    start_supervised!(%{
      id: :second,
      start: {SnapshotReader, :start_link, [[name: :mq_promex_second, snapshot: %{snapshot | subscribed?: false}]]}
    })

    handler_id = "mq-promex-dup-#{inspect(self())}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        [[:prom_ex, :plugin, :mq, :reader, :subscribed], [:prom_ex, :plugin, :mq, :reader, :buffer_len]],
        fn event, measurements, metadata, test_pid -> send(test_pid, {:telemetry, event, measurements, metadata}) end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    log = capture_log(fn -> PromEx.execute_reader_metrics({__MODULE__, :twins, []}) end)

    meta = %{component: "orders", topic: "orders"}
    assert_receive {:telemetry, [:prom_ex, :plugin, :mq, :reader, :subscribed], %{value: 0}, ^meta}
    assert_receive {:telemetry, [:prom_ex, :plugin, :mq, :reader, :buffer_len], %{value: 4}, ^meta}
    assert log =~ "source=mq_readers"
    assert capture_log(fn -> PromEx.execute_reader_metrics({__MODULE__, :twins, []}) end) == ""
  end

  test "отказ одного reader'а — отказ сбора группы readers, а не component; остальные собраны" do
    snapshot = %{reader_snapshot() | buffer_len: 1}

    start_supervised!(%{
      id: :first,
      start: {SnapshotReader, :start_link, [[name: :mq_promex_first, snapshot: snapshot]]}
    })

    start_supervised!(%{id: :second, start: {CrashingReader, :start_link, [[name: :mq_promex_second]]}})
    handler_id = "mq-promex-collect-#{inspect(self())}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        [[:prom_ex, :plugin, :mq, :collect, :error], [:prom_ex, :plugin, :mq, :reader, :buffer_len]],
        fn event, measurements, metadata, test_pid -> send(test_pid, {:telemetry, event, measurements, metadata}) end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    log = capture_log(fn -> assert :ok = PromEx.execute_reader_metrics({__MODULE__, :twins, []}) end)

    assert log =~ "сбор метрик пропущен (mq reader orders)"
    assert_receive {:telemetry, [:prom_ex, :plugin, :mq, :collect, :error], %{count: 1}, %{collector: :readers}}
    assert_receive {:telemetry, [:prom_ex, :plugin, :mq, :reader, :buffer_len], %{value: 1}, %{component: "orders"}}
  end

  test "одна component с разными topic — не повтор" do
    snapshot = reader_snapshot()

    start_supervised!(%{
      id: :first,
      start: {SnapshotReader, :start_link, [[name: :mq_promex_first, snapshot: snapshot]]}
    })

    start_supervised!(%{
      id: :second,
      start: {SnapshotReader, :start_link, [[name: :mq_promex_second, snapshot: %{snapshot | topic: "payments"}]]}
    })

    assert capture_log(fn -> PromEx.execute_reader_metrics({__MODULE__, :twins, []}) end) == ""
  end

  describe "снимок состояния reader'а" do
    @buffer [:prom_ex, :plugin, :mq, :reader, :buffer_len]
    @pending [:prom_ex, :plugin, :mq, :reader, :pending]
    @age [:prom_ex, :plugin, :mq, :reader, :pending_age_seconds]
    @subscribed [:prom_ex, :plugin, :mq, :reader, :subscribed]

    test "общие gauge'и читаются из snapshot/1" do
      on_exit(&reset_labels/0)

      snapshot = %{
        reader_snapshot()
        | buffer_len: 7,
          chunk_remaining: 3,
          pending?: true,
          pending_age_seconds: 2,
          subscribed?: false
      }

      start_supervised!(%{
        id: :snapshot,
        start: {SnapshotReader, :start_link, [[name: :mq_promex_snapshot, snapshot: snapshot]]}
      })

      attach([@buffer, @pending, @age, @subscribed])
      assert :ok = PromEx.execute_reader_metrics({__MODULE__, :snapshot_reader, []})

      meta = %{component: "orders", topic: "orders"}
      assert_receive {:telemetry, @buffer, %{value: 7}, ^meta}
      assert_receive {:telemetry, @pending, %{value: 1}, ^meta}
      assert_receive {:telemetry, @age, %{value: 2}, ^meta}
      assert_receive {:telemetry, @subscribed, %{value: 0}, ^meta}
    end

    test "модуль reader'а выведен из живого процесса" do
      start_supervised!(%{
        id: :snapshot,
        start:
          {SnapshotReader, :start_link, [[name: :mq_promex_inferred, snapshot: %{reader_snapshot() | buffer_len: 4}]]}
      })

      attach([@buffer])
      assert :ok = PromEx.execute_reader_metrics({__MODULE__, :inferred_reader, []})

      assert_receive {:telemetry, @buffer, %{value: 4}, %{component: "orders", topic: "orders"}}
    end

    test "reader без snapshot/1 не наблюдается, даже если отдаёт metrics/1 и info/1" do
      state = %{
        metrics: %{
          topic: "orders",
          buffer_len: 7,
          chunk_remaining: 3,
          pending: 1,
          pending_age_seconds: 2,
          subscribed: 0
        },
        info: %{topic: "orders", buffer_len: 7, chunk_remaining: 3, pending?: true, subscribed?: false}
      }

      start_supervised!(%{
        id: :legacy,
        start: {LegacyReader, :start_link, [[name: :mq_promex_legacy, state: state]]}
      })

      attach([@buffer, @pending, @age, @subscribed])
      log = capture_log(fn -> assert :ok = PromEx.execute_reader_metrics({__MODULE__, :legacy_reader, []}) end)

      assert log == ""
      refute_received {:telemetry, _, _, _}
    end

    test "читатель без snapshot/1 пропускается, сбор не падает" do
      start_supervised!(%{id: :bare, start: {BareReader, :start_link, [[name: :mq_promex_bare]]}})

      attach([@buffer])
      log = capture_log(fn -> assert :ok = PromEx.execute_reader_metrics({__MODULE__, :bare_reader, []}) end)

      assert log == ""
      refute_received {:telemetry, @buffer, _, _}
    end
  end

  describe "DLQ reader" do
    @dlq_pending [:prom_ex, :plugin, :mq, :dlq_reader, :pending]
    @dlq_readers {__MODULE__, :dlq_readers, []}

    test "dlq_readers: строит группу с gauge pending" do
      assert [%{group_name: :mq_dlq_reader_poll_metrics, metrics: [metric]}] =
               PromEx.polling_metrics(otp_app: :core, dlq_readers: @dlq_readers)

      assert %Telemetry.Metrics.LastValue{
               name: [:core, :prom_ex, :mq, :dlq_reader, :pending],
               event_name: @dlq_pending,
               tags: [:component, :topic]
             } = metric
    end

    test "pending — максимум по component и topic" do
      on_exit(&reset_labels/0)

      start_supervised!(%{
        id: :first,
        start:
          {SnapshotReader, :start_link,
           [[name: :mq_promex_dlq_first, snapshot: %{reader_snapshot() | topic: "orders.dlq", pending?: false}]]}
      })

      start_supervised!(%{
        id: :second,
        start:
          {SnapshotReader, :start_link,
           [[name: :mq_promex_dlq_second, snapshot: %{reader_snapshot() | topic: "orders.dlq", pending?: true}]]}
      })

      attach([@dlq_pending])
      log = capture_log(fn -> assert :ok = PromEx.execute_dlq_reader_metrics(@dlq_readers) end)

      assert log =~ "source=mq_dlq_readers"
      assert_receive {:telemetry, @dlq_pending, %{value: 1}, %{component: "orders", topic: "orders.dlq"}}
    end
  end

  describe "возраст pending stream reader" do
    @pending_age [:prom_ex, :plugin, :mq, :reader, :pending_age_seconds]

    test "gauge с метками component и topic" do
      assert [%{metrics: metrics}] = PromEx.polling_metrics(otp_app: :core, stream_readers: @readers)
      age = Enum.find(metrics, &(&1.name == [:core, :prom_ex, :mq, :reader, :pending_age_seconds]))

      assert %Telemetry.Metrics.LastValue{tags: [:component, :topic]} = age
    end

    test "возраст берётся из снимка; при повторе — максимум" do
      on_exit(&reset_labels/0)

      snapshot = %{reader_snapshot() | pending?: true, pending_age_seconds: 5}

      start_supervised!(%{
        id: :first,
        start: {SnapshotReader, :start_link, [[name: :mq_promex_first, snapshot: snapshot]]}
      })

      start_supervised!(%{
        id: :second,
        start:
          {SnapshotReader, :start_link, [[name: :mq_promex_second, snapshot: %{snapshot | pending_age_seconds: 1}]]}
      })

      attach([@pending_age])
      capture_log(fn -> assert :ok = PromEx.execute_reader_metrics({__MODULE__, :twins, []}) end)

      assert_receive {:telemetry, @pending_age, %{value: 5}, %{component: "orders", topic: "orders"}}
    end

    test "пустой pending — 0" do
      start_supervised!(%{
        id: :first,
        start: {SnapshotReader, :start_link, [[name: :mq_promex_first, snapshot: reader_snapshot()]]}
      })

      attach([@pending_age])
      assert :ok = PromEx.execute_reader_metrics({__MODULE__, :single, []})

      assert_receive {:telemetry, @pending_age, %{value: 0}, %{component: "orders", topic: "orders"}}
    end
  end

  describe "чтение Kafka" do
    @kafka_readers {__MODULE__, :kafka_readers, []}
    @lease [:prom_ex, :plugin, :mq, :kafka_reader, :lease]
    @lag_messages [:prom_ex, :plugin, :mq, :kafka_reader, :lag_messages]
    @lag_seconds [:prom_ex, :plugin, :mq, :kafka_reader, :lag_seconds]

    test "счётчики — sum по count: засев нулём не прибавляет единицу" do
      assert [%{metrics: metrics}] = PromEx.event_metrics(otp_app: :core)
      by_name = Map.new(metrics, &{&1.name, &1})

      for {name, tags} <- [
            {[:offset_reset, :total], [:topic]},
            {[:decode_drop, :total], [:topic]},
            {[:read_errors, :total], [:topic, :reason]},
            {[:commit_errors, :total], [:topic, :reason]}
          ] do
        assert %Telemetry.Metrics.Sum{measurement: :count, tags: ^tags} =
                 Map.fetch!(by_name, [:core, :prom_ex, :mq, :kafka | name])
      end

      read_errors = Map.fetch!(by_name, [:core, :prom_ex, :mq, :kafka, :read_errors, :total])
      assert read_errors.tag_values.(%{topic: "t", reason: :lease}) == %{topic: "t", reason: "lease"}
    end

    test "polling-группа строится только с kafka_readers:" do
      assert [] = PromEx.polling_metrics(otp_app: :core)

      assert [%{group_name: :mq_kafka_reader_poll_metrics, metrics: metrics}] =
               PromEx.polling_metrics(otp_app: :core, kafka_readers: @kafka_readers)

      assert Enum.map(metrics, & &1.name) == [
               [:core, :prom_ex, :mq, :kafka_reader, :lease],
               [:core, :prom_ex, :mq, :kafka_reader, :lag_messages],
               [:core, :prom_ex, :mq, :kafka_reader, :lag_seconds]
             ]
    end

    test "владелец аренды: отставание по партициям, неизвестное — без значения" do
      now = System.os_time(:millisecond)

      start_kafka_reader!(%{
        lease?: true,
        pending?: false,
        topic: "orders",
        partitions: %{
          0 => %{high_wm_offset: 10, committed_offset: 4, committed_ts: now - 5_000, buffered: 0},
          1 => %{high_wm_offset: nil, committed_offset: 3, committed_ts: nil, buffered: 0}
        }
      })

      attach([@lease, @lag_messages, @lag_seconds])
      assert :ok = PromEx.execute_kafka_reader_metrics(@kafka_readers)

      assert_receive {:telemetry, @lease, %{value: 1}, %{component: "orders", topic: "orders"}}
      assert_receive {:telemetry, @lag_messages, %{value: 6}, %{component: "orders", topic: "orders", partition: 0}}
      assert_receive {:telemetry, @lag_seconds, %{value: seconds}, %{partition: 0}}
      assert seconds >= 5 and seconds < 6
      refute_received {:telemetry, _event, _measurements, %{partition: 1}}
    end

    test "нода без аренды — нули по известным партициям" do
      start_kafka_reader!(%{
        lease?: false,
        pending?: false,
        topic: "orders",
        partitions: %{0 => %{high_wm_offset: nil, committed_offset: nil, committed_ts: nil, buffered: 0}}
      })

      attach([@lease, @lag_messages, @lag_seconds])
      assert :ok = PromEx.execute_kafka_reader_metrics(@kafka_readers)

      assert_receive {:telemetry, @lease, %{value: 0}, %{component: "orders", topic: "orders"}}
      assert_receive {:telemetry, @lag_messages, %{value: 0}, %{partition: 0}}
      assert_receive {:telemetry, @lag_seconds, %{value: 0}, %{partition: 0}}
    end

    test "метка partition — строка" do
      assert [%{metrics: metrics}] = PromEx.polling_metrics(otp_app: :core, kafka_readers: @kafka_readers)
      lag = Enum.find(metrics, &(&1.name == [:core, :prom_ex, :mq, :kafka_reader, :lag_messages]))

      assert lag.tag_values.(%{component: "c", topic: "t", partition: 3}) == %{
               component: "c",
               topic: "t",
               partition: "3"
             }
    end
  end

  @doc false
  def single, do: [%{component: "orders", name: :mq_promex_first}]

  @doc false
  def snapshot_reader, do: [%{component: "orders", name: :mq_promex_snapshot, module: SnapshotReader}]

  @doc false
  def legacy_reader, do: [%{component: "orders", name: :mq_promex_legacy, module: LegacyReader}]

  @doc false
  def inferred_reader, do: [%{component: "orders", name: :mq_promex_inferred}]

  @doc false
  def bare_reader, do: [%{component: "orders", name: :mq_promex_bare}]

  @doc false
  def kafka_readers, do: [%{component: "orders", name: :mq_promex_kafka}]

  @doc false
  def dlq_readers do
    [
      %{component: "orders", name: :mq_promex_dlq_first},
      %{component: "orders", name: :mq_promex_dlq_second}
    ]
  end

  defp reset_labels do
    for {{Core.PromEx.Labels, _source} = key, _value} <- :persistent_term.get(), do: :persistent_term.erase(key)
  end

  defp reader_snapshot do
    %{
      buffer_len: 0,
      chunk_remaining: 0,
      pending?: false,
      pending_age_seconds: 0,
      subscribed?: true,
      topic: "orders",
      details: %{}
    }
  end

  defp start_kafka_reader!(info) do
    start_supervised!(%{id: :kafka, start: {StubReader, :start_link, [[name: :mq_promex_kafka, info: info]]}})
  end

  defp attach(events) do
    handler_id = "mq-promex-kafka-#{inspect(self())}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        events,
        fn event, measurements, metadata, test_pid -> send(test_pid, {:telemetry, event, measurements, metadata}) end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
