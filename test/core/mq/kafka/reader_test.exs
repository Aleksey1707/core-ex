defmodule Core.Mq.Kafka.ReaderTest do
  # Читатель ходит в Postgres из своего процесса с первого тика аренды: общий sandbox.
  use Core.DataCase,
    async: false

  import ExUnit.CaptureLog

  alias Core.Error
  alias Core.KafkaFake
  alias Core.Mq
  alias Core.Mq.Kafka.Reader
  alias Core.Mq.Kafka.Reader.Store

  @topic "topic_a"
  @sub "sub"

  setup do
    client = :"kafka_reader_fake_#{System.unique_integer([:positive])}"
    start_supervised!({KafkaFake, client: client, topics: %{@topic => 2}})

    {:ok, client: client}
  end

  test "get отдаёт запись с ключом, заголовками, телом и позицией; commit пишет смещение и ack", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{5, "k-1", "body", [{"Name", "created"}]}], 10)

    assert {:ok, message} = Reader.get(reader, 100)
    assert message.topic == Mq.Topic.new!(@topic)
    assert message.key == Mq.Key.new!("k-1")
    assert message.headers == %{"name" => "created"}
    assert message.body == "body"
    assert message.position == %Mq.Position{partition: 0, offset: 5}

    assert :ok = Reader.commit(reader)
    assert Store.offsets(TestRepo, @sub, @topic) == %{0 => 6}
    assert %{acks: [5]} = KafkaFake.subscription(client, @topic, 0)
    assert :empty = Reader.get(reader, 0)
  end

  test "get без commit отдаёт то же сообщение", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}, {1, "k", "b", []}], 2)

    assert {:ok, %{body: "a"}} = Reader.get(reader, 100)
    assert {:ok, %{body: "a"}} = Reader.get(reader, 0)
    assert :ok = Reader.commit(reader)
    assert {:ok, %{body: "b"}} = Reader.get(reader, 0)
  end

  test "commit без сообщения в работе — ошибка", %{client: client} do
    reader = start_reader!(client)

    assert {:error, %Error{code: :nothing_to_commit}} = Reader.commit(reader)
  end

  test "пустые ключ и значение — key: nil и tombstone", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{0, "", "", []}], 1)

    assert {:ok, %Mq.Message{key: nil, body: nil}} = Reader.get(reader, 100)
  end

  test "без смещения — подписка с earliest, опцией — с latest", %{client: client} do
    start_reader!(client)
    await_subscribed(client, 0)

    assert %{begin_offset: :earliest} = KafkaFake.subscription(client, @topic, 1)

    other = :"kafka_reader_fake_#{System.unique_integer([:positive])}"
    start_supervised!(Supervisor.child_spec({KafkaFake, client: other, topics: %{@topic => 1}}, id: other))
    start_reader!(other, subscriber_name: Mq.SubscriberName.new!("latest"), initial_offset: :latest, name: :latest)
    await_subscribed(other, 0)

    assert %{begin_offset: :latest} = KafkaFake.subscription(other, @topic, 0)
  end

  test "после рестарта чтение продолжается с зафиксированного смещения", %{client: client} do
    lease = Store.new_lease()
    :ok = Store.acquire(TestRepo, @sub, @topic, lease, 30_000)
    :ok = Store.commit(TestRepo, @sub, @topic, lease, 1, 42)
    :ok = Store.release(TestRepo, @sub, @topic, lease)

    start_reader!(client)
    await_subscribed(client, 1)

    assert %{begin_offset: 42} = KafkaFake.subscription(client, @topic, 1)
    assert %{begin_offset: :earliest} = KafkaFake.subscription(client, @topic, 0)
  end

  test "партиции обходятся по кругу", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 1)

    :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a0", []}, {1, "k", "a1", []}], 2)
    :ok = KafkaFake.deliver(client, @topic, 1, [{0, "k", "b0", []}, {1, "k", "b1", []}], 2)

    bodies =
      for _ <- 1..4 do
        {:ok, %{body: body}} = Reader.get(reader, 100)
        :ok = Reader.commit(reader)
        body
      end

    assert bodies == ~w(a0 b0 a1 b1)
  end

  test "нода без аренды не подписана и отдаёт :empty", %{client: client} do
    :ok = Store.acquire(TestRepo, @sub, @topic, Store.new_lease(), 30_000)

    reader = start_reader!(client)

    assert :empty = Reader.get(reader, 50)
    assert %{subscriber: nil} = KafkaFake.subscription(client, @topic, 0)
    assert %{lease?: false} = Reader.info(reader)
  end

  test "устаревшая нода: commit отказывает, подписка и сообщение в работе сбрасываются", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)
    assert {:ok, _} = Reader.get(reader, 100)

    take_over!()

    log =
      capture_log(fn ->
        assert {:error, %Error{code: :lease_lost}} = Reader.commit(reader)
      end)

    assert log =~ "аренда"
    assert Store.offsets(TestRepo, @sub, @topic) == %{}
    assert :empty = Reader.get(reader, 0)
    assert %{subscriber: nil} = KafkaFake.subscription(client, @topic, 0)
  end

  test "аренда, перехваченная при продлении, — отписка и :empty", %{client: client} do
    reader = start_reader!(client, lease_ttl_ms: 300)
    await_subscribed(client, 0)

    capture_log(fn ->
      take_over!()
      await(fn -> KafkaFake.subscription(client, @topic, 0).subscriber == nil end)
    end)

    assert :empty = Reader.get(reader, 0)
  end

  test "остановленная нода отдаёт аренду, следующая берёт её сразу", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)
    stop_supervised!(Reader)
    refute Process.alive?(reader)

    assert :ok = Store.acquire(TestRepo, @sub, @topic, Store.new_lease(), 30_000)
  end

  test "OFFSET_OUT_OF_RANGE — error в лог, телеметрия сброса и переподписка с earliest", %{client: client} do
    lease = Store.new_lease()
    :ok = Store.acquire(TestRepo, @sub, @topic, lease, 30_000)
    :ok = Store.commit(TestRepo, @sub, @topic, lease, 0, 100)
    :ok = Store.release(TestRepo, @sub, @topic, lease)

    attach_telemetry([[:core, :mq, :kafka, :offset_reset]])

    start_reader!(client)
    await_subscribed(client, 0)
    assert %{begin_offset: 100, subscribes: 1} = KafkaFake.subscription(client, @topic, 0)

    log =
      capture_log(fn ->
        :ok = KafkaFake.fetch_error(client, @topic, 0, :offset_out_of_range)
        await(fn -> KafkaFake.subscription(client, @topic, 0).subscribes == 2 end)
      end)

    assert log =~ "offset_out_of_range" or log =~ "вне лога"
    assert %{begin_offset: :earliest} = KafkaFake.subscription(client, @topic, 0)
    assert_receive {:telemetry, _event, %{count: 1}, %{topic: @topic, partition: 0}}
  end

  test "перезапуск консьюмера — переподписка с зафиксированного смещения", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{7, "k", "a", []}, {8, "k", "b", []}], 9)
    assert {:ok, %{body: "a"}} = Reader.get(reader, 100)
    assert :ok = Reader.commit(reader)
    assert {:ok, %{body: "b"}} = Reader.get(reader, 0)

    log =
      capture_log(fn ->
        :ok = KafkaFake.restart_consumer(client, @topic, 0)
        await(fn -> KafkaFake.subscription(client, @topic, 0).subscriber == reader end)
      end)

    assert log =~ "переподписка"
    assert %{begin_offset: 8} = KafkaFake.subscription(client, @topic, 0)
    assert {:error, %Error{code: :nothing_to_commit}} = Reader.commit(reader)
  end

  test "неизвестный топик — ошибка в лог, читатель жив и отдаёт :empty", %{client: client} do
    log =
      capture_log(fn ->
        reader = start_reader!(client, topic: Mq.Topic.new!("missing"))
        assert :empty = Reader.get(reader, 50)
        assert Process.alive?(reader)
      end)

    assert log =~ "unknown_topic_or_partition"
  end

  test "новые партиции получают подписку", %{client: client} do
    reader = start_reader!(client, partitions_interval_ms: 20)
    await_subscribed(client, 1)

    :ok = KafkaFake.set_partitions(client, @topic, 3)

    capture_log(fn -> await(fn -> subscribed?(client, 2, reader) end) end)

    assert subscribed?(client, 0, reader)
    assert subscribed?(client, 1, reader)
  end

  test "info: high_wm_offset последней пачки и ts последнего закоммиченного по партиции", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{3, "k", "a", []}], 17)
    assert {:ok, _} = Reader.get(reader, 100)
    assert :ok = Reader.commit(reader)

    assert %{lease?: true, pending?: false, topic: @topic, partitions: %{0 => partition}} = Reader.info(reader)
    assert partition == %{high_wm_offset: 17, committed_offset: 4, committed_ts: 3, buffered: 0}
  end

  test "info: зафиксированное смещение из базы до первого commit, потеря аренды сбрасывает партиции",
       %{client: client} do
    lease = Store.new_lease()
    :ok = Store.acquire(TestRepo, @sub, @topic, lease, 30_000)
    :ok = Store.commit(TestRepo, @sub, @topic, lease, 0, 4)
    :ok = Store.release(TestRepo, @sub, @topic, lease)

    reader = start_reader!(client)
    await_subscribed(client, 0)
    :ok = KafkaFake.deliver(client, @topic, 0, [{4, "k", "a", []}], 9)
    assert {:ok, _} = Reader.get(reader, 100)

    assert %{partitions: %{0 => %{high_wm_offset: 9, committed_offset: 4, committed_ts: nil}}} = Reader.info(reader)

    take_over!()
    capture_log(fn -> assert {:error, %Error{code: :lease_lost}} = Reader.commit(reader) end)

    assert %{lease?: false, partitions: %{0 => partition}} = Reader.info(reader)
    assert partition == %{high_wm_offset: nil, committed_offset: nil, committed_ts: nil, buffered: 0}
  end

  test "info: пропущенная запись зафиксирована — отставания по ней нет", %{client: client} do
    reader = start_reader!(client)
    await_subscribed(client, 0)

    :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", [{"", "x"}]}], 1)
    capture_log(fn -> assert :empty = Reader.get(reader, 50) end)

    assert Store.offsets(TestRepo, @sub, @topic) == %{0 => 1}
    assert %{partitions: %{0 => %{high_wm_offset: 1, committed_offset: 1}}} = Reader.info(reader)
  end

  test "info: перезапущенный читатель без аренды знает партиции с сохранённым смещением", %{client: client} do
    lease = Store.new_lease()
    :ok = Store.acquire(TestRepo, @sub, @topic, lease, 30_000)
    :ok = Store.commit(TestRepo, @sub, @topic, lease, 1, 4)

    reader = start_reader!(client)

    assert %{lease?: false, partitions: %{1 => partition} = partitions} = Reader.info(reader)
    assert map_size(partitions) == 1
    assert partition == %{high_wm_offset: nil, committed_offset: nil, committed_ts: nil, buffered: 0}
  end

  describe "snapshot" do
    test "пустой reader: общая форма снимка, партиции в details", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)

      snapshot = Reader.snapshot(reader)
      info = Reader.info(reader)

      assert snapshot.topic == info.topic
      assert snapshot.buffer_len == 0
      assert snapshot.chunk_remaining == 0
      refute snapshot.pending?
      assert snapshot.pending_age_seconds == 0
      assert snapshot.subscribed? == info.lease?
      assert snapshot.details.partitions == info.partitions
    end

    test "snapshot считает возраст pending и показывает буфер партиции", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)

      :ok =
        KafkaFake.deliver(
          client,
          @topic,
          0,
          [{0, "k", "a", []}, {1, "k", "b", []}],
          2,
          ts: System.os_time(:millisecond) - 2_500
        )

      assert {:ok, %{body: "a"}} = Reader.get(reader, 100)

      snapshot = Reader.snapshot(reader)

      assert snapshot.pending?
      assert_in_delta snapshot.pending_age_seconds, 2.5, 0.5
      assert snapshot.buffer_len == 1
      assert snapshot.details.partitions[0].buffered == 1

      assert :ok = Reader.commit(reader)
      assert %{pending?: false, pending_age_seconds: 0} = Reader.snapshot(reader)
    end
  end

  describe "заявка на готовность" do
    test "пустой буфер: один ответ на пришедшую пачку", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 1)

      assert {:ok, ref} = Reader.notify_when_ready(reader, self())
      refute_receive {:mq_ready, _}, 50

      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)
      :ok = KafkaFake.deliver(client, @topic, 1, [{0, "k", "b", []}], 1)

      assert_receive {:mq_ready, ^ref}
      refute_receive {:mq_ready, _}, 50
    end

    test "непустой буфер: ответ сразу", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)
      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)
      await(fn -> Reader.info(reader).partitions[0].buffered == 1 end)

      assert {:ok, ref} = Reader.notify_when_ready(reader, self())

      assert_received {:mq_ready, ^ref}
    end

    test "нода без аренды не отвечает", %{client: client} do
      :ok = Store.acquire(TestRepo, @sub, @topic, Store.new_lease(), 30_000)
      reader = start_reader!(client)

      assert {:ok, _ref} = Reader.notify_when_ready(reader, self())

      refute_receive {:mq_ready, _}, 50
    end

    test "get с таймаутом не перебивает чужую заявку", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)

      assert {:ok, ref} = Reader.notify_when_ready(reader, self())

      task = Task.async(fn -> Reader.get(reader, 2_000) end)

      # `get` упирается в занятый слот и переходит на опрос, не заменяя чужую заявку.
      Process.sleep(50)
      assert %{ready_request: {pid, ^ref}} = :sys.get_state(reader)
      assert pid == self()
      assert Process.alive?(task.pid)

      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)

      assert_receive {:mq_ready, ^ref}
      assert {:ok, %{body: "a"}} = Task.await(task)
    end

    test "get с таймаутом ставит заявку на процесс вызывающего", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)

      task = Task.async(fn -> Reader.get(reader, 2_000) end)

      await(fn ->
        case :sys.get_state(reader) do
          %{ready_request: {pid, _ref}} -> pid == task.pid
          _other -> false
        end
      end)

      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)

      assert {:ok, %{body: "a"}} = Task.await(task)
      assert %{ready_request: nil} = :sys.get_state(reader)
    end
  end

  describe "события метрик" do
    @events [
      [:core, :mq, :kafka, :offset_reset],
      [:core, :mq, :kafka, :decode_drop],
      [:core, :mq, :kafka, :read_error],
      [:core, :mq, :kafka, :commit_error]
    ]

    test "счётчики засеяны нулём при старте по каждой причине", %{client: client} do
      attach_telemetry(@events)
      start_reader!(client)

      assert_receive {:telemetry, [_, _, _, :offset_reset], %{count: 0}, %{topic: @topic}}
      assert_receive {:telemetry, [_, _, _, :decode_drop], %{count: 0}, %{topic: @topic}}

      for reason <- ~w(subscribe consumer_down lease)a,
          do: assert_receive({:telemetry, [_, _, _, :read_error], %{count: 0}, %{topic: @topic, reason: ^reason}})

      for reason <- ~w(lease_lost failed)a,
          do: assert_receive({:telemetry, [_, _, _, :commit_error], %{count: 0}, %{topic: @topic, reason: ^reason}})
    end

    test "commit устаревшей ноды — commit_error lease_lost", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)
      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)
      assert {:ok, _} = Reader.get(reader, 100)
      attach_telemetry(@events)

      take_over!()
      capture_log(fn -> assert {:error, %Error{code: :lease_lost}} = Reader.commit(reader) end)

      assert_receive {:telemetry, [_, _, _, :commit_error], %{count: 1}, %{topic: @topic, reason: :lease_lost}}
    end

    test "смещение не записано — commit_error failed", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)
      :ok = KafkaFake.deliver(client, @topic, 0, [{0, "k", "a", []}], 1)
      assert {:ok, _} = Reader.get(reader, 100)
      attach_telemetry(@events)

      TestRepo.query!("ALTER TABLE mq_kafka_offsets RENAME TO mq_kafka_offsets_gone")

      assert {:error, %Error{code: :commit_failed}} = Reader.commit(reader)
      assert_receive {:telemetry, [_, _, _, :commit_error], %{count: 1}, %{topic: @topic, reason: :failed}}
    end

    test "неизвестный топик — read_error subscribe", %{client: client} do
      attach_telemetry(@events)

      capture_log(fn ->
        start_reader!(client, topic: Mq.Topic.new!("missing"))
        assert_receive {:telemetry, [_, _, _, :read_error], %{count: 1}, %{topic: "missing", reason: :subscribe}}
      end)
    end

    test "перезапуск консьюмера — read_error consumer_down", %{client: client} do
      reader = start_reader!(client)
      await_subscribed(client, 0)
      attach_telemetry(@events)

      capture_log(fn ->
        :ok = KafkaFake.restart_consumer(client, @topic, 0)
        await(fn -> KafkaFake.subscription(client, @topic, 0).subscriber == reader end)
      end)

      assert_receive {:telemetry, [_, _, _, :read_error], %{count: 1}, %{topic: @topic, reason: :consumer_down}}
    end

    test "аренда не продлена — read_error lease", %{client: client} do
      start_reader!(client, lease_ttl_ms: 300)
      await_subscribed(client, 0)
      attach_telemetry(@events)

      capture_log(fn ->
        TestRepo.query!("ALTER TABLE mq_kafka_leases RENAME TO mq_kafka_leases_gone")
        assert_receive {:telemetry, [_, _, _, :read_error], %{count: 1}, %{topic: @topic, reason: :lease}}, 1_000
      end)
    end
  end

  test "мусор в опциях — ArgumentError на старте", %{client: client} do
    for {opts, expected} <- [
          {[initial_offset: :first], "invalid value for :initial_offset option"},
          {[prefetch_count: 0], "invalid value for :prefetch_count option"},
          {[repo: "TestRepo"], "invalid value for :repo option"},
          {[client: nil], "invalid value for :client option: ожидается атом, получено nil"},
          {[lease_ttl: 1_000], "unknown options [:lease_ttl]"}
        ] do
      %ArgumentError{message: message} =
        assert_raise(ArgumentError, fn -> Reader.start_link(reader_opts(client, opts)) end)

      assert message =~ "Core.Mq.Kafka.Reader.start_link/1: #{expected}"
    end
  end

  defp start_reader!(client, opts \\ []) do
    start_supervised!({Reader, reader_opts(client, opts)})
  end

  defp reader_opts(client, opts) do
    Keyword.merge(
      [
        client: client,
        topic: Mq.Topic.new!(@topic),
        subscriber_name: Mq.SubscriberName.new!(@sub),
        repo: TestRepo,
        retry_min_ms: 10,
        retry_max_ms: 20
      ],
      opts
    )
  end

  defp take_over! do
    query =
      from(l in "mq_kafka_leases",
        where: l.subscriber_name == ^@sub and l.topic == ^@topic,
        update: [set: [locked_until: fragment("clock_timestamp() - interval '1 second'")]]
      )

    {1, _} = TestRepo.update_all(query, [])
    :ok = Store.acquire(TestRepo, @sub, @topic, Store.new_lease(), 30_000)
  end

  defp await_subscribed(client, partition) do
    await(fn -> is_pid(KafkaFake.subscription(client, @topic, partition).subscriber) end)
  end

  defp subscribed?(client, partition, reader) do
    match?([_], :ets.lookup(client, {:consumer, @topic, partition})) and
      KafkaFake.subscription(client, @topic, partition).subscriber == reader
  end

  defp await(fun, attempts \\ 200) do
    cond do
      fun.() ->
        :ok

      attempts > 0 ->
        Process.sleep(5)
        await(fun, attempts - 1)

      true ->
        flunk("условие не наступило")
    end
  end

  defp attach_telemetry(events) do
    test = self()
    handler = "#{inspect(test)}-#{inspect(events)}"

    :ok =
      :telemetry.attach_many(
        handler,
        events,
        fn event, measurements, metadata, pid -> send(pid, {:telemetry, event, measurements, metadata}) end,
        test
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end
end
