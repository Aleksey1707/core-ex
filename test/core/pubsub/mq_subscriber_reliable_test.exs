defmodule Core.PubSub.MqSubscriberReliableTest do
  # Экспортёр span'ов — глобальный ресурс SDK.
  use ExUnit.Case,
    async: false

  import ExUnit.CaptureLog

  alias Core.Context
  alias Core.Error
  alias Core.Mq
  alias Core.Mq.Message
  alias Core.MqFake
  alias Core.Otel
  alias Core.OtelFixture
  alias Core.PubSub.MqSubscriberReliable
  alias Core.Repo

  require Error

  # Reader с дорогим пустым опросом: своё умолчание интервала, как у `Core.Mq.Dlq.Reader`.
  defmodule SlowPollReader do
    @moduledoc false
    @behaviour Core.Mq.ReaderReliable

    @impl true
    defdelegate get(reader, timeout), to: MqFake.QueueReader

    @impl true
    defdelegate commit(reader), to: MqFake.QueueReader

    @impl true
    def default_poll_interval_ms, do: 60_000
  end

  setup do
    topic = Mq.Topic.new!("products")

    {:ok, topic: topic, reader: MqFake.QueueReader.new([message(topic, "body")]), context: Context.new()}
  end

  defmodule ExitReader do
    @moduledoc false

    def get(_reader, _timeout), do: exit({:noproc, {GenServer, :call, [:reader, :get]}})

    def commit(_reader), do: :ok
  end

  test "exit reader'а не роняет подписчика", %{topic: topic, context: context} do
    sub =
      start_sub(:unused, topic, "sub-exit", fn _m, _d, _c -> :ok end, reader_module: ExitReader)

    assert :ok = MqSubscriberReliable.subscribe(sub, :data, context)

    log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

    assert log =~ "MQ reader недоступен"
    assert Process.alive?(sub)
  end

  test "два подписчика читают свои очереди независимо", %{topic: topic, context: context} do
    parent = self()

    on = fn message, data, _ctx ->
      send(parent, {:got, data, message.body})
      :ok
    end

    a = start_sub(MqFake.QueueReader.new([message(topic, "body")]), topic, "sub-a", on)
    b = start_sub(MqFake.QueueReader.new([message(topic, "body")]), topic, "sub-b", on)

    assert :ok = MqSubscriberReliable.subscribe(a, :a, context)
    assert :ok = MqSubscriberReliable.subscribe(b, :b, context)

    assert :processed = MqSubscriberReliable.run_once(a)
    assert :processed = MqSubscriberReliable.run_once(b)

    assert_receive {:got, :a, "body"}
    assert_receive {:got, :b, "body"}
  end

  test "ошибка handler → без commit, redelivery", %{
    reader: reader,
    topic: topic,
    context: context
  } do
    parent = self()
    {:ok, counter} = Agent.start_link(fn -> 0 end)

    on = fn _message, _data, _ctx ->
      n = Agent.get_and_update(counter, &{&1, &1 + 1})

      if n == 0 do
        send(parent, :failed)
        {:error, Error.app(__MODULE__, code: :fail, ns: :pubsub, message: "boom")}
      else
        send(parent, :ok)
        :ok
      end
    end

    sub = start_sub(reader, topic, "sub-retry", on)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    log =
      capture_log(fn ->
        assert :error = MqSubscriberReliable.run_once(sub)
      end)

    assert_receive :failed
    assert log =~ "pubsub reliable on_message: boom"

    assert :processed = MqSubscriberReliable.run_once(sub)
    assert_receive :ok
  end

  test "исключение в on_message → без commit, subscriber не падает, redelivery", %{
    reader: reader,
    topic: topic,
    context: context
  } do
    parent = self()
    {:ok, counter} = Agent.start_link(fn -> 0 end)

    on = fn _message, _data, _ctx ->
      n = Agent.get_and_update(counter, &{&1, &1 + 1})

      if n == 0 do
        send(parent, :raised)
        raise "boom"
      else
        send(parent, :ok)
        :ok
      end
    end

    sub = start_sub(reader, topic, "sub-crash", on)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    log =
      capture_log(fn ->
        assert :error = MqSubscriberReliable.run_once(sub)
      end)

    assert_receive :raised
    assert log =~ "pubsub reliable on_message"
    assert Process.alive?(sub)

    assert :processed = MqSubscriberReliable.run_once(sub)
    assert_receive :ok
  end

  test "исключение в from_message → без commit, subscriber не падает", %{
    reader: reader,
    topic: topic,
    context: context
  } do
    {:ok, sub} =
      start_supervised(
        {MqSubscriberReliable,
         reader_module: MqFake.QueueReader,
         reader: reader,
         from_message: fn _m -> raise "decode boom" end,
         on_message: fn _m, _d, _c -> :ok end,
         topic: Mq.Topic.value(topic),
         poll_interval_ms: 60_000},
        id: {:sub, "sub-from-crash"}
      )

    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    log =
      capture_log(fn ->
        assert :error = MqSubscriberReliable.run_once(sub)
      end)

    assert log =~ "pubsub reliable from_message"
    assert Process.alive?(sub)
  end

  test "{:skip, _} → commit", %{reader: reader, topic: topic, context: context} do
    on = fn _message, _data, _ctx -> {:skip, :ignored} end
    sub = start_sub(reader, topic, "sub-skip", on)

    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)
    assert :processed = MqSubscriberReliable.run_once(sub)
    assert :idle = MqSubscriberReliable.run_once(sub)
  end

  describe "фильтр до разбора тела" do
    test "отвергнутое сообщение коммитится без from_message", %{topic: topic, context: context} do
      reader = MqFake.QueueReader.new([message(topic, "b1", %{"name" => "other"}), message(topic, "b2")])
      parent = self()
      attach_cycle_telemetry(parent)

      on = fn message, _d, _c ->
        send(parent, {:handled, message})
        :ok
      end

      from_message = fn %Message{body: body} ->
        send(parent, {:decoded, body})
        {:ok, body}
      end

      sub =
        start_sub(reader, topic, "sub-filter", on,
          from_message: from_message,
          filter: fn %Message{headers: headers} -> headers["name"] == "product_created" end
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      assert :filtered = MqSubscriberReliable.run_once(sub)
      assert_receive {:cycle, :filtered}
      refute_received {:decoded, _}
      refute_received {:handled, _}

      assert :processed = MqSubscriberReliable.run_once(sub)
      assert_received {:decoded, "b2"}
      assert_received {:handled, "b2"}
      assert :idle = MqSubscriberReliable.run_once(sub)
    end

    test "исключение в фильтре — без commit, subscriber не падает", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      filter = fn _m ->
        if Agent.get_and_update(calls, &{&1, &1 + 1}) == 0,
          do: raise("filter boom"),
          else: true
      end

      sub = start_sub(reader, topic, "sub-filter-crash", fn _m, _d, _c -> :ok end, filter: filter)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "pubsub reliable filter: filter завершился исключением"
      assert Process.alive?(sub)
      assert :processed = MqSubscriberReliable.run_once(sub)
    end

    test "не-boolean из фильтра — ошибка без commit", %{reader: reader, topic: topic, context: context} do
      sub = start_sub(reader, topic, "sub-filter-result", fn _m, _d, _c -> :ok end, filter: fn _m -> :yes end)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "pubsub reliable filter: неожиданный результат :yes"
      capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)
    end

    test "ошибка фильтра после max_attempts уходит в DLQ", %{reader: reader, topic: topic, context: context} do
      writer = MqFake.Writer.new()

      sub =
        start_sub(reader, topic, "sub-filter-dlq", fn _m, _d, _c -> :ok end,
          filter: fn _m -> raise "filter boom" end,
          max_attempts: 1,
          dlq_writer: MqFake.Writer,
          dlq_handle: writer
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn -> assert :dlq = MqSubscriberReliable.run_once(sub) end)
      assert :idle = MqSubscriberReliable.run_once(sub)

      assert [dead] = MqFake.Writer.published(writer)
      assert dead.body == "body"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-error")) =~ "filter завершился исключением"
    end
  end

  test "drain: один :tick обрабатывает пачку без ожидания poll_interval", %{context: context} do
    topic = Mq.Topic.new!("drain_topic")
    reader = MqFake.QueueReader.new(Enum.map(1..5, &message(topic, "b#{&1}")))

    parent = self()
    attach_cycle_telemetry(parent)

    on = fn _message, _data, _ctx ->
      send(parent, :handled)
      :ok
    end

    sub = start_sub(reader, topic, "sub-drain", on)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    send(sub, :tick)

    for _ <- 1..5 do
      assert_receive :handled, 500
      assert_receive {:cycle, :processed}, 500
    end

    assert_receive {:cycle, :idle}, 500
    refute_receive :handled, 200
  end

  test "первый :idle после работы усыпляет процесс", %{context: context} do
    topic = Mq.Topic.new!("hibernate_topic")
    reader = MqFake.QueueReader.new(Enum.map(1..3, &message(topic, "b#{&1}")))

    attach_cycle_telemetry(self())

    sub = start_sub(reader, topic, "sub-hibernate", fn _m, _d, _c -> :ok end)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    send(sub, :tick)

    assert_receive {:cycle, :idle}, 500
    assert eventually(fn -> hibernated?(sub) end)
  end

  test "повторный :idle процесс не усыпляет", %{context: context} do
    topic = Mq.Topic.new!("hibernate_repeat_topic")
    reader = MqFake.QueueReader.new([message(topic, "b1")])

    attach_cycle_telemetry(self())

    sub = start_sub(reader, topic, "sub-hibernate-repeat", fn _m, _d, _c -> :ok end, poll_interval_ms: 20)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    for _ <- 1..3, do: assert_receive({:cycle, :idle}, 500)

    refute eventually(fn -> hibernated?(sub) end, 10)
  end

  test "старт подписки без сообщений процесс не усыпляет", %{context: context} do
    topic = Mq.Topic.new!("hibernate_start_topic")

    attach_cycle_telemetry(self())

    sub = start_sub(MqFake.QueueReader.new(), topic, "sub-hibernate-start", fn _m, _d, _c -> :ok end)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    send(sub, :tick)

    assert_receive {:cycle, :idle}, 500
    refute eventually(fn -> hibernated?(sub) end, 10)
  end

  describe "интервал опроса по умолчанию" do
    test "без poll_interval_ms — умолчание reader'а", %{topic: topic, context: context} do
      attach_cycle_telemetry(self())
      sub = start_polling_sub(SlowPollReader, topic, "sub-slow-default", [])
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      refute_receive {:cycle, _}, 300
    end

    test "явный poll_interval_ms побеждает умолчание reader'а", %{topic: topic, context: context} do
      attach_cycle_telemetry(self())
      sub = start_polling_sub(SlowPollReader, topic, "sub-slow-explicit", poll_interval_ms: 20)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      assert_receive {:cycle, :idle}, 300
    end

    test "reader без своего умолчания — 100 мс", %{topic: topic, context: context} do
      attach_cycle_telemetry(self())
      sub = start_polling_sub(MqFake.QueueReader, topic, "sub-fast-default", [])
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      assert_receive {:cycle, :idle}, 300
    end
  end

  describe "заявка на готовность" do
    setup %{topic: topic} do
      reader = :"ready_reader_#{System.unique_integer([:positive])}"
      start_supervised!({MqFake.ReadyQueueReader, name: reader, messages: [message(topic, "first")]})

      {:ok, reader: reader}
    end

    test "в простое reader не опрашивается, новое сообщение читается сразу", ctx do
      parent = self()
      attach_cycle_telemetry(parent)

      on = fn message, _data, _ctx ->
        send(parent, {:handled, message.body})
        :ok
      end

      sub =
        start_sub(ctx.reader, ctx.topic, "sub-ready", on, reader_module: MqFake.ReadyQueueReader, poll_interval_ms: 20)

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, ctx.context)

      assert_receive {:handled, "first"}, 500
      assert_receive {:cycle, :processed}, 500
      assert_receive {:cycle, :idle}, 500
      refute_receive {:cycle, _}, 200

      :ok = MqFake.ReadyQueueReader.push(ctx.reader, message(ctx.topic, "second"))

      assert_receive {:handled, "second"}, 100
    end

    test "упавший reader — повтор чтения с паузой", ctx do
      attach_cycle_telemetry(self())

      sub =
        start_sub(ctx.reader, ctx.topic, "sub-ready-down", fn _m, _d, _c -> :ok end,
          reader_module: MqFake.ReadyQueueReader,
          poll_interval_ms: 20
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, ctx.context)
      assert_receive {:cycle, :idle}, 500

      capture_log(fn ->
        :ok = stop_supervised(ctx.reader)
        assert_receive {:cycle, :error}, 500
      end)
    end
  end

  test "контекст живёт одно сообщение: shadow copy не растёт", %{topic: topic, context: context} do
    reader = MqFake.QueueReader.new(Enum.map(1..3, &message(topic, "b#{&1}")))
    parent = self()

    on = fn _message, _data, ctx ->
      send(parent, {:ctx, ctx})
      :ok
    end

    sub =
      start_sub(reader, topic, "sub-ctx", on, context_factory: fn -> Repo.Sc.init(Context.new()) end)

    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    for _ <- 1..3, do: assert(:processed = MqSubscriberReliable.run_once(sub))

    contexts =
      for _ <- 1..3,
          do:
            (
              assert_received {:ctx, ctx}
              ctx
            )

    # у каждого сообщения свой контекст, и его ETS-таблица удалена после обработки
    unique = Enum.uniq(contexts)

    assert length(unique) == 3

    assert Enum.all?(contexts, fn ctx ->
             :ets.info(Context.find(ctx, :shadow_copy)) == :undefined
           end)
  end

  describe "ядовитое сообщение" do
    test "после max_attempts уходит в DLQ и коммитится", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      dlq = MqFake.Writer.new()
      parent = self()
      attach_dlq_telemetry(parent)

      on = fn _message, _data, _ctx ->
        {:error, Error.app(__MODULE__, code: :poison, ns: :pubsub, message: "яд")}
      end

      sub =
        start_sub(reader, topic, "sub-poison", on,
          dlq_writer: MqFake.Writer,
          dlq_handle: dlq,
          max_attempts: 3
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log =
        capture_log(fn ->
          assert :error = MqSubscriberReliable.run_once(sub)
          assert :error = MqSubscriberReliable.run_once(sub)
          assert :dlq = MqSubscriberReliable.run_once(sub)
        end)

      assert log =~ "сообщение отправлено в DLQ после 3 попыток"
      assert_receive {:dlq, %{topic: "products", dlq_topic: "products.dlq", reason: :exhausted}}

      # сообщение закоммичено — топик разблокирован
      assert :idle = MqSubscriberReliable.run_once(sub)
      assert MqFake.QueueReader.pending(reader) == 0

      assert [dead] = MqFake.Writer.published(dlq)
      assert dead.body == "body"
      assert Mq.Topic.value(dead.topic) == "products.dlq"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-source-topic")) == "products"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-attempts")) == "3"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-reason")) == "exhausted"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-error")) =~ "яд"
    end

    test "сбой публикации в DLQ не теряет сообщение", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      dlq = MqFake.Writer.new(fail_at: 0)

      on = fn _message, _data, _ctx ->
        {:error, Error.app(__MODULE__, code: :poison, ns: :pubsub, message: "яд")}
      end

      sub =
        start_sub(reader, topic, "sub-dlq-down", on,
          dlq_writer: MqFake.Writer,
          dlq_handle: dlq,
          max_attempts: 1
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log =
        capture_log(fn ->
          assert :error = MqSubscriberReliable.run_once(sub)
        end)

      assert log =~ "не удалось отправить сообщение в DLQ"
      assert MqFake.QueueReader.pending(reader) == 1
    end

    test "без dlq_writer сообщение остаётся в топике", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      on = fn _message, _data, _ctx ->
        {:error, Error.app(__MODULE__, code: :poison, ns: :pubsub, message: "яд")}
      end

      sub = start_sub(reader, topic, "sub-no-dlq", on, max_attempts: 1)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log =
        capture_log(fn ->
          assert :error = MqSubscriberReliable.run_once(sub)
        end)

      assert log =~ "DLQ не настроен"
      assert MqFake.QueueReader.pending(reader) == 1
    end

    test "успех сбрасывает счётчик попыток", %{topic: topic, context: context} do
      reader = MqFake.QueueReader.new([message(topic, "first"), message(topic, "second")])
      dlq = MqFake.Writer.new()
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      on = fn _message, _data, _ctx ->
        n = Agent.get_and_update(counter, &{&1, &1 + 1})

        if n == 0,
          do: {:error, Error.app(__MODULE__, code: :once, ns: :pubsub, message: "разок")},
          else: :ok
      end

      sub =
        start_sub(reader, topic, "sub-reset", on,
          dlq_writer: MqFake.Writer,
          dlq_handle: dlq,
          max_attempts: 2
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn ->
        assert :error = MqSubscriberReliable.run_once(sub)
      end)

      # вторая попытка того же сообщения успешна: счётчик обнулён,
      # следующее сообщение начинает с первой попытки
      assert :processed = MqSubscriberReliable.run_once(sub)
      assert :processed = MqSubscriberReliable.run_once(sub)
      assert MqFake.Writer.published(dlq) == []
    end
  end

  describe "отказ без повторов" do
    test "{:reject, _} из on_message — сразу в DLQ и commit", %{reader: reader, topic: topic, context: context} do
      dlq = MqFake.Writer.new()
      parent = self()
      attach_dlq_telemetry(parent)
      on = fn _m, _d, _c -> {:reject, Error.app(__MODULE__, code: :invariant, ns: :pubsub, message: "инвариант")} end

      sub = start_sub(reader, topic, "sub-reject", on, dlq_writer: MqFake.Writer, dlq_handle: dlq, max_attempts: 5)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :dlq = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "сообщение отклонено и отправлено в DLQ"
      assert_receive {:dlq, %{topic: "products", dlq_topic: "products.dlq", reason: :rejected}}
      assert :idle = MqSubscriberReliable.run_once(sub)
      assert MqFake.QueueReader.pending(reader) == 0

      assert [dead] = MqFake.Writer.published(dlq)
      assert dead.body == "body"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-reason")) == "rejected"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-attempts")) == "1"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-error")) =~ "инвариант"
    end

    test "{:reject, _} из from_message — в DLQ без on_message", %{reader: reader, topic: topic, context: context} do
      dlq = MqFake.Writer.new()
      parent = self()

      on = fn message, _d, _c ->
        send(parent, {:handled, message})
        :ok
      end

      from_message = fn _m -> {:reject, Error.app(__MODULE__, code: :undecodable, ns: :pubsub, message: "не Avro")} end

      sub =
        start_sub(reader, topic, "sub-reject-decode", on,
          from_message: from_message,
          dlq_writer: MqFake.Writer,
          dlq_handle: dlq
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn -> assert :dlq = MqSubscriberReliable.run_once(sub) end)

      refute_received {:handled, _}
      assert :idle = MqSubscriberReliable.run_once(sub)
      assert [dead] = MqFake.Writer.published(dlq)
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-reason")) == "rejected"
      assert Mq.Message.find_header(dead, Mq.HeaderKey.new!("x-dlq-error")) =~ "не Avro"
    end

    test "без dlq_writer — error в лог, без commit", %{reader: reader, topic: topic, context: context} do
      on = fn _m, _d, _c -> {:reject, Error.app(__MODULE__, code: :invariant, ns: :pubsub, message: "инвариант")} end

      sub = start_sub(reader, topic, "sub-reject-no-dlq", on)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "[error]"
      assert log =~ "сообщение отклонено, DLQ не настроен"
      assert MqFake.QueueReader.pending(reader) == 1
    end

    test "{:reject, _} не с %Error{} — неожиданный результат", %{reader: reader, topic: topic, context: context} do
      dlq = MqFake.Writer.new()

      sub =
        start_sub(reader, topic, "sub-reject-shape", fn _m, _d, _c -> {:reject, :bad} end,
          dlq_writer: MqFake.Writer,
          dlq_handle: dlq
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "неожиданный результат {:reject, :bad}"
      assert MqFake.Writer.published(dlq) == []
    end

    test "{:reject, _} не с %Error{} из from_message — ошибка без commit", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      sub =
        start_sub(reader, topic, "sub-reject-decode-shape", fn _m, _d, _c -> :ok end,
          from_message: fn _m -> {:reject, :bad} end
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      log = capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      assert log =~ "pubsub reliable from_message: неожиданный результат {:reject, :bad}"
      assert Process.alive?(sub)
      assert MqFake.QueueReader.pending(reader) == 1
    end
  end

  test "unsubscribe + subscribe не удваивают цикл опроса", %{
    reader: reader,
    topic: topic,
    context: context
  } do
    parent = self()
    attach_cycle_telemetry(parent)

    on = fn _message, _data, _ctx ->
      send(parent, :handled)
      :ok
    end

    sub = start_sub(reader, topic, "sub-timer", on, poll_interval_ms: 30)

    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)
    assert :ok = MqSubscriberReliable.unsubscribe(sub, context)
    assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

    assert_receive :handled, 500
    refute_receive :handled, 200
  end

  describe "подписка при старте" do
    test "subscribe: true — сообщения обрабатываются без subscribe/3", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      parent = self()

      on = fn message, data, _ctx ->
        send(parent, {:got, data, message.body})
        :ok
      end

      sub =
        start_sub(reader, topic, "sub-on-start", on,
          subscribe: true,
          subscribe_data: :boot,
          poll_interval_ms: 30
        )

      assert_receive {:got, :boot, "body"}, 500

      assert {:error, %Error{code: :already_subscribed}} =
               MqSubscriberReliable.subscribe(sub, :again, context)
    end

    test "по умолчанию процесс не подписан", %{reader: reader, topic: topic} do
      sub = start_sub(reader, topic, "sub-default", fn _m, _d, _c -> :ok end)

      assert :not_subscribed = MqSubscriberReliable.run_once(sub)
    end

    test "недопустимое значение subscribe: — ArgumentError на старте", %{reader: reader, topic: topic} do
      Process.flag(:trap_exit, true)

      capture_log(fn ->
        %ArgumentError{message: message} =
          assert_raise(ArgumentError, fn ->
            MqSubscriberReliable.start_link(sub_opts(reader, topic, subscribe: "yes"))
          end)

        assert message =~ "invalid value for :subscribe option: expected boolean"
      end)
    end

    test "subscribe_data: без subscribe: true — ArgumentError на старте", %{
      reader: reader,
      topic: topic
    } do
      Process.flag(:trap_exit, true)

      capture_log(fn ->
        %ArgumentError{message: message} =
          assert_raise(ArgumentError, fn ->
            MqSubscriberReliable.start_link(sub_opts(reader, topic, subscribe_data: :boot))
          end)

        assert message =~ "опция :subscribe_data задаётся только с subscribe: true"
      end)
    end
  end

  describe "опции старта" do
    test "start_link: :name не той формы — ArgumentError схемы", %{reader: reader, topic: topic} do
      assert_raise ArgumentError, ~r/^Core\.PubSub\.MqSubscriberReliable\.start_link\/1: invalid value for :name/, fn ->
        MqSubscriberReliable.start_link(sub_opts(reader, topic, name: "subscriber"))
      end
    end

    test "child_spec: :shutdown — опция shutdown:, по умолчанию 30 000" do
      assert %{shutdown: 30_000} = MqSubscriberReliable.child_spec([])
      assert %{shutdown: :brutal_kill} = MqSubscriberReliable.child_spec(shutdown: :brutal_kill)
    end

    test "неизвестная опция — ArgumentError", %{reader: reader, topic: topic} do
      assert start_error(sub_opts(reader, topic, dlq: "products.dlq")) =~
               "Core.PubSub.MqSubscriberReliable.start_link/1: unknown options [:dlq]"
    end

    test "нет обязательной опции — ArgumentError", %{reader: reader, topic: topic} do
      for key <- ~w(reader_module reader from_message on_message)a do
        assert start_error(Keyword.delete(sub_opts(reader, topic, []), key)) =~
                 "Core.PubSub.MqSubscriberReliable.start_link/1: required #{inspect(key)} option not found"
      end
    end

    test "значение не той формы — ArgumentError с именем опции", %{reader: reader, topic: topic} do
      for {key, value, expected} <- [
            {:reader_module, "MqFake.QueueReader", "ожидается модуль"},
            {:reader, nil, "ожидается значение"},
            {:from_message, fn _m, _d -> :ok end, "expected function of arity 1"},
            {:on_message, fn _m -> :ok end, "expected function of arity 3"},
            {:context_factory, fn _ -> Context.new() end, "expected function of arity 0"},
            {:filter, fn _m, _d -> true end, "expected function of arity 1"},
            {:poll_interval_ms, 0, "expected positive integer"},
            {:retry_max_ms, -1, "expected positive integer"},
            {:max_attempts, 0, "expected positive integer"},
            {:dlq_writer, "MqFake.Writer", "expected atom"},
            {:dlq_topic, "", "ожидается непустая строка"},
            {:topic, topic, "ожидается непустая строка"},
            {:shutdown, :kill, "ожидается неотрицательное целое"}
          ] do
        assert start_error(sub_opts(reader, topic, [{key, value}])) =~
                 "Core.PubSub.MqSubscriberReliable.start_link/1: invalid value for #{inspect(key)} option: #{expected}"
      end
    end

    test "dlq_handle: обязателен с dlq_writer и только с ним", %{reader: reader, topic: topic} do
      for opts <- [[dlq_writer: MqFake.Writer], [dlq_writer: MqFake.Writer, dlq_handle: nil]] do
        assert start_error(sub_opts(reader, topic, opts)) =~
                 "Core.PubSub.MqSubscriberReliable.start_link/1: нет обязательной при :dlq_writer опции :dlq_handle"
      end

      assert start_error(sub_opts(reader, topic, dlq_handle: MqFake.Writer.new())) =~
               "Core.PubSub.MqSubscriberReliable.start_link/1: опция :dlq_handle задаётся только с :dlq_writer"
    end

    test "nil в name:, dlq_writer: и dlq_handle: — как их отсутствие", %{reader: reader, topic: topic} do
      assert %{id: MqSubscriberReliable} = MqSubscriberReliable.child_spec(name: nil)

      {:ok, sub} = MqSubscriberReliable.start_link(sub_opts(reader, topic, name: nil, dlq_writer: nil, dlq_handle: nil))

      assert :not_subscribed = MqSubscriberReliable.run_once(sub)
      GenServer.stop(sub)
    end
  end

  describe "трассировка" do
    setup do
      :ok = OtelFixture.attach()
      :ok
    end

    test "span обработки продолжает трейс из заголовков", %{topic: topic, context: context} do
      headers = Otel.span("cmd", fn -> Otel.inject(%{"name" => "product_created"}) end)
      reader = MqFake.QueueReader.new([message(topic, "body", headers)])

      sub = start_sub(reader, topic, "sub-trace", fn _m, _d, _c -> :ok end)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)
      assert :processed = MqSubscriberReliable.run_once(sub)

      spans = OtelFixture.drain()
      command = OtelFixture.find(spans, "cmd")
      process = OtelFixture.find(spans, "process products")

      assert process.kind == :consumer
      assert process.trace_id == command.trace_id
      assert process.parent_span_id == command.span_id
      assert process.attributes["messaging.operation.type"] == "process"
      assert process.attributes["messaging.destination.name"] == "products"
      assert process.attributes["messaging.message.id"] == "agg-1"
      assert process.attributes["core.pubsub.attempt"] == 1
    end

    test "ошибка обработчика — статус span'а :error", %{
      reader: reader,
      topic: topic,
      context: context
    } do
      on = fn _m, _d, _c ->
        {:error, Error.app(__MODULE__, code: :fail, ns: :pubsub, message: "boom")}
      end

      sub = start_sub(reader, topic, "sub-trace-error", on)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn -> assert :error = MqSubscriberReliable.run_once(sub) end)

      process = OtelFixture.drain() |> OtelFixture.find("process products")

      assert {:error, "boom"} = process.status
      assert process.attributes["error.type"] == "pubsub/fail"
      assert process.attributes["core.error.kind"] == "app"
    end

    test "уход в DLQ отмечается на span'е", %{reader: reader, topic: topic, context: context} do
      writer = MqFake.Writer.new()

      on = fn _m, _d, _c ->
        {:error, Error.app(__MODULE__, code: :fail, ns: :pubsub, message: "boom")}
      end

      sub =
        start_sub(reader, topic, "sub-trace-dlq", on,
          max_attempts: 1,
          dlq_writer: MqFake.Writer,
          dlq_handle: writer
        )

      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn -> assert :dlq = MqSubscriberReliable.run_once(sub) end)

      process = OtelFixture.drain() |> OtelFixture.find("process products")

      assert process.attributes["core.pubsub.dlq_topic"] == "products.dlq"
      assert process.attributes["core.pubsub.dlq_reason"] == "exhausted"
    end

    test "отказ отмечается на span'е причиной rejected", %{reader: reader, topic: topic, context: context} do
      writer = MqFake.Writer.new()
      on = fn _m, _d, _c -> {:reject, Error.app(__MODULE__, code: :invariant, ns: :pubsub, message: "инвариант")} end

      sub = start_sub(reader, topic, "sub-trace-reject", on, dlq_writer: MqFake.Writer, dlq_handle: writer)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)

      capture_log(fn -> assert :dlq = MqSubscriberReliable.run_once(sub) end)

      process = OtelFixture.drain() |> OtelFixture.find("process products")

      assert process.attributes["core.pubsub.dlq_reason"] == "rejected"
      assert process.attributes["error.type"] == "pubsub/invariant"
    end

    test "отфильтрованное сообщение span'а не открывает", %{reader: reader, topic: topic, context: context} do
      sub = start_sub(reader, topic, "sub-trace-filter", fn _m, _d, _c -> :ok end, filter: fn _m -> false end)
      assert :ok = MqSubscriberReliable.subscribe(sub, nil, context)
      assert :filtered = MqSubscriberReliable.run_once(sub)

      assert OtelFixture.drain() == []
    end
  end

  # ---

  defp start_sub(reader, topic, name, on_message, opts \\ []) do
    child_opts = sub_opts(reader, topic, [on_message: on_message] ++ opts)

    {:ok, sub} = start_supervised({MqSubscriberReliable, child_opts}, id: {:sub, name})

    sub
  end

  defp start_polling_sub(reader_module, topic, name, opts) do
    child_opts =
      MqFake.QueueReader.new()
      |> sub_opts(topic, reader_module: reader_module)
      |> Keyword.delete(:poll_interval_ms)
      |> Keyword.merge(opts)

    {:ok, sub} = start_supervised({MqSubscriberReliable, child_opts}, id: {:sub, name})
    sub
  end

  defp sub_opts(reader, topic, opts) do
    Keyword.merge(
      [
        reader_module: MqFake.QueueReader,
        reader: reader,
        from_message: fn m -> {:ok, m} end,
        on_message: fn _m, _d, _c -> :ok end,
        topic: Mq.Topic.value(topic),
        poll_interval_ms: 60_000
      ],
      opts
    )
  end

  defp start_error(opts) do
    %ArgumentError{message: message} = assert_raise(ArgumentError, fn -> MqSubscriberReliable.start_link(opts) end)
    message
  end

  defp message(topic, body, headers \\ %{"name" => "product_created"}) do
    {:ok, message} = Message.new(topic, headers, body, Mq.Key.new!("agg-1"))

    message
  end

  # Начиная с OTP 29 `gen_server` спит в своей `loop_hibernate`, а не в `:erlang.hibernate/3`.
  defp hibernated?(pid) do
    case Process.info(pid, :current_function) do
      {:current_function, {:erlang, :hibernate, 3}} -> true
      {:current_function, {:gen_server, :loop_hibernate, _arity}} -> true
      _other -> false
    end
  end

  defp eventually(check, attempts \\ 50) do
    cond do
      check.() ->
        true

      attempts == 0 ->
        false

      true ->
        Process.sleep(10)
        eventually(check, attempts - 1)
    end
  end

  defp attach_cycle_telemetry(parent) do
    attach("cycle", [:core, :mq, :subscriber, :cycle], parent, fn metadata ->
      {:cycle, metadata.result}
    end)
  end

  defp attach_dlq_telemetry(parent) do
    attach("dlq", [:core, :mq, :subscriber, :dlq], parent, fn metadata ->
      {:dlq, metadata}
    end)
  end

  defp attach(prefix, event, parent, to_message) do
    handler_id = "sub-#{prefix}-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        event,
        fn _event, _measurements, metadata, test_pid ->
          send(test_pid, to_message.(metadata))
        end,
        parent
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
