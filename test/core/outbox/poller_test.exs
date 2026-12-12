defmodule Core.Outbox.PollerTest do
  use Core.DataCase,
    async: false

  import ExUnit.CaptureLog

  alias Core.Context
  alias Core.Error
  alias Core.Mq
  alias Core.MqFake
  alias Core.Outbox
  alias Core.Outbox.Delivery
  alias Core.Outbox.Delivery.Failure
  alias Core.Outbox.Poller
  alias Core.Outbox.Record
  alias Core.Outbox.Repo.Pg.Schema

  @repo Core.Config.outbox_repo()

  defmodule ExitingWriter do
    @moduledoc false

    def put(writer, message), do: put_many(writer, [message])

    def put_many(_writer, _messages),
      do: exit({:noproc, {GenServer, :call, [:writer, :put_many]}})
  end

  defmodule BadIndexWriter do
    @moduledoc false

    alias Core.Error

    require Error

    def put(writer, message), do: put_many(writer, [message])

    def put_many(_writer, messages) when is_list(messages) do
      {:error, length(messages), Error.app(__MODULE__, code: :bad_index, ns: :mq, message: "индекс вне пачки")}
    end
  end

  defmodule SlowWriter do
    @moduledoc false

    def put(writer, message) do
      put_many(writer, [message])
    end

    def put_many({writer, delay_ms}, messages) when is_list(messages) do
      Process.sleep(delay_ms)
      MqFake.Writer.put_many(writer, messages)
    end
  end

  defmodule FailureDelivery do
    @moduledoc false

    alias Core.Error
    alias Core.Outbox.Delivery.Failure

    require Error

    def publish(delivery, record), do: publish_many(delivery, [record])

    def publish_many(%{class: class, index: index, code: code}, _records) do
      error = Error.app(__MODULE__, code: code, ns: :outbox, message: "delivery failed")

      {:error, index, %Failure{class: class, error: error}}
    end
  end

  defmodule LegacyErrorDelivery do
    @moduledoc false

    alias Core.Error

    require Error

    def publish(delivery, record), do: publish_many(delivery, [record])

    def publish_many(_delivery, _records) do
      {:error, 0, Error.app(__MODULE__, code: :legacy_failed, ns: :outbox, message: "legacy failed")}
    end
  end

  setup do
    writer = MqFake.Writer.new()
    handler_id = "outbox-poller-#{inspect(self())}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        [
          [:core, :outbox, :poller, :cycle],
          [:core, :outbox, :delivery],
          [:core, :outbox, :delivery, :failure]
        ],
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    {:ok, context: Context.new(), writer: writer}
  end

  defp start_poller(delivery, opts \\ [])

  defp start_poller(%Delivery.Mq{writer_module: module, writer: handle}, opts) do
    name = Keyword.get_lazy(opts, :name, fn -> :"outbox-poller-#{System.unique_integer([:positive])}" end)
    on_exit(fn -> :persistent_term.erase(Core.Outbox.Supervisor.Mark) end)

    start_supervised!(
      {Core.Outbox.Supervisor,
       enabled: true,
       cluster_query: nil,
       pollers: [[name: name, label: "test", via: {module, handle}]],
       poll_interval_ms: Keyword.get(opts, :poll_interval_ms, 60_000),
       idle_min_ms: Keyword.get(opts, :idle_min_ms, 50),
       batch_size: Keyword.get(opts, :batch_size, 10),
       lock_duration_seconds: 30,
       max_attempts: Keyword.get(opts, :max_attempts, 3),
       published_ttl_seconds: 60,
       cleaner_interval_ms: 86_400_000}
    )

    Process.whereis(name)
  end

  # Чужая реализация Delivery в дерево не подставляется: оно собирает Delivery.Mq над
  # writer'ом. Класс record/legacy проверяем на прямом поллере с отметкой дерева.
  defp start_poller({module, delivery}, opts) do
    name = Keyword.get_lazy(opts, :name, fn -> :"outbox-poller-#{System.unique_integer([:positive])}" end)
    on_exit(fn -> :persistent_term.erase(Core.Outbox.Supervisor.Mark) end)
    :ok = Core.Outbox.Supervisor.Mark.put([{name, :all}])

    start_supervised!(
      {Poller,
       name: name,
       repo: @repo,
       delivery_module: module,
       delivery: delivery,
       poll_interval_ms: Keyword.get(opts, :poll_interval_ms, 60_000),
       idle_min_ms: Keyword.get(opts, :idle_min_ms, 50),
       batch_size: Outbox.BatchSize.new!(Keyword.get(opts, :batch_size, 10)),
       lock_duration: Outbox.LockDuration.new!(30),
       max_attempts: Outbox.Attempts.new!(Keyword.get(opts, :max_attempts, 3))}
    )

    Process.whereis(name)
  end

  test "child_spec: :id равен :name, иначе модуль" do
    assert %{id: Poller} = Poller.child_spec([])
    assert %{id: :notifications} = Poller.child_spec(name: :notifications)
    assert %{id: Poller} = Poller.child_spec(name: nil)
  end

  test "child_spec: :shutdown из опций, по умолчанию 30 000 мс" do
    assert %{shutdown: 30_000} = Poller.child_spec([])
    assert %{shutdown: :brutal_kill} = Poller.child_spec(shutdown: :brutal_kill)
  end

  describe "опции старта" do
    test "вне дерева очереди поллер не стартует — ArgumentError" do
      assert init_error(poller_opts()) =~
               "Core.Outbox.Poller.init/1: поллер :outside_tree не из отметки дерева очереди — " <>
                 "поллер стартует только из Core.Outbox.Supervisor"
    end

    test "неизвестная опция — ArgumentError" do
      opts = Keyword.put(poller_opts(), :poll_interval, 1_000)

      assert start_error(opts) =~ "Core.Outbox.Poller.start_link/1: unknown options [:poll_interval]"
    end

    test "нет обязательной опции — ArgumentError" do
      for key <- ~w(
            name repo delivery_module delivery poll_interval_ms idle_min_ms batch_size lock_duration max_attempts
          )a do
        assert start_error(Keyword.delete(poller_opts(), key)) =~
                 "Core.Outbox.Poller.start_link/1: required #{inspect(key)} option not found"
      end
    end

    test "значение не той формы — ArgumentError с именем опции" do
      for {key, value, expected} <- [
            {:name, nil, "ожидается атом, получено nil"},
            {:repo, "Repo", ~s(ожидается модуль, получено "Repo")},
            {:delivery_module, nil, "ожидается модуль, получено nil"},
            {:poll_interval_ms, 0, "expected positive integer, got: 0"},
            {:idle_min_ms, "50", ~s(expected positive integer, got: "50")},
            {:batch_size, 10, "ожидается %Core.Outbox.BatchSize{}, получено 10"},
            {:lock_duration, 30, "ожидается %Core.Outbox.LockDuration{}, получено 30"},
            {:max_attempts, 3, "ожидается %Core.Outbox.Attempts{}, получено 3"},
            {:topics, ["orders"], "ожидается :all, {:only, [String.t()]} или {:except, [String.t()]}"},
            {:context_factory, fn _ -> Context.new() end, "expected function of arity 0"},
            {:shutdown, "30s", "ожидается неотрицательное целое, :infinity или :brutal_kill"}
          ] do
        assert start_error(Keyword.put(poller_opts(), key, value)) =~
                 "Core.Outbox.Poller.start_link/1: invalid value for #{inspect(key)} option: #{expected}"
      end
    end
  end

  defp poller_opts do
    [
      name: :outside_tree,
      repo: @repo,
      delivery_module: Delivery.Mq,
      delivery: :delivery,
      poll_interval_ms: 60_000,
      idle_min_ms: 50,
      batch_size: Outbox.BatchSize.new!(10),
      lock_duration: Outbox.LockDuration.new!(30),
      max_attempts: Outbox.Attempts.new!(3)
    ]
  end

  defp start_error(opts) do
    %ArgumentError{message: message} = assert_raise(ArgumentError, fn -> Poller.start_link(opts) end)
    message
  end

  defp init_error(opts) do
    Process.flag(:trap_exit, true)

    assert {{:error, {%ArgumentError{message: message}, _stack}}, _log} =
             with_log(fn -> Poller.start_link(opts) end)

    message
  end

  defp append_record(context, name) do
    {:ok, record} =
      Record.new(
        Outbox.Topic.new!("products"),
        Outbox.Key.new!("agg-1"),
        Outbox.Name.new!(name),
        %{"n" => name},
        %{"name" => name, "aggr_id" => "agg-1"}
      )

    :ok = @repo.append([record], context)
    record
  end

  defp status_of(id) do
    id_str = Outbox.ID.format(id, :full)
    TestRepo.one(from(r in Schema, where: r.id == ^id_str, select: r.status))
  end

  defp attempts_of(id) do
    id_str = Outbox.ID.format(id, :full)
    TestRepo.one(from(r in Schema, where: r.id == ^id_str, select: r.attempts))
  end

  defp capture_module_logs(module, level, fun) do
    Logger.put_module_level(module, level)

    try do
      capture_log(fun)
    after
      Logger.delete_module_level(module)
    end
  end

  test "run_once публикует в MQ и помечает published", %{writer: writer, context: context} do
    record = append_record(context, "created")
    delivery = Delivery.Mq.new(MqFake.Writer, writer)
    poller = start_poller(delivery)

    log =
      capture_module_logs(Poller, :debug, fn ->
        assert :processed = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :published
    assert log =~ "Опрос outbox: пакет size=1 опубликовано=1 повтор=0 провалено=0"
    assert log =~ "Outbox опубликован: id=#{Outbox.ID.format(record.id, :hex)}"

    assert_receive {:telemetry, [:core, :outbox, :delivery], %{count: 1}, %{outcome: :published, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :processed}}

    assert measurements.batch_size == 1
    assert measurements.published == 1
    assert measurements.retry == 0
    assert measurements.failed == 0
    assert is_integer(measurements.duration)

    assert [message] = MqFake.Writer.published(writer)
    assert message.body == Jason.encode!(%{"n" => "created"})
    assert Mq.Message.find_header(message, Mq.HeaderKey.new!("name")) == "created"
    assert Mq.Message.find_header(message, Mq.HeaderKey.new!("aggr_id")) == "agg-1"
  end

  test "время публикации реальное при остановленных часах", %{writer: writer, context: context} do
    :ok = Core.Clock.Test.global()
    on_exit(&Core.Clock.Test.private/0)
    :ok = Core.Clock.Test.freeze(~U[2000-01-01 00:00:00Z])
    record = append_record(context, "frozen")
    poller = start_poller(Delivery.Mq.new(MqFake.Writer, writer))

    assert :processed = Poller.run_once(poller)

    id = Outbox.ID.format(record.id, :full)
    times = TestRepo.one(from(r in Schema, where: r.id == ^id, select: [r.created_at, r.updated_at, r.published_at]))

    for at <- times, do: assert_in_delta(DateTime.to_unix(at), System.os_time(:second), 5)
  end

  test "transport-отказ → retry, attempts не растёт и запись не уходит в failed", %{
    context: context
  } do
    record = append_record(context, "retry")
    delivery = Delivery.Mq.new(MqFake.Writer, MqFake.Writer.new(fail_at: 0))
    poller = start_poller(delivery, max_attempts: 1)

    log =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :new
    assert log =~ "class=transport"
    assert log =~ "ошибка=publish failed at 0"
    refute log =~ "Outbox окончательно провален"

    assert_receive {:telemetry, [:core, :outbox, :delivery], %{count: 1}, %{outcome: :retry, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :delivery, :failure], %{count: 1},
                    %{class: :transport, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :retry}}

    assert measurements.retry == 1

    _ =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :new
    assert attempts_of(record.id) == 0
  end

  test "record-отказ растит attempts и уходит в failed по max_attempts", %{context: context} do
    record = append_record(context, "fail")
    delivery = {FailureDelivery, %{class: :record, index: 0, code: :record_failed}}
    poller = start_poller(delivery, max_attempts: 2)

    _ =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :new
    assert attempts_of(record.id) == 1

    assert_receive {:telemetry, [:core, :outbox, :delivery, :failure], %{count: 1},
                    %{class: :record, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :retry}}

    log =
      capture_module_logs(Poller, :debug, fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :failed
    assert attempts_of(record.id) == 2
    assert log =~ "Outbox окончательно провален"
    assert log =~ "class=record"
    assert log =~ "Опрос outbox: пакет size=1 опубликовано=0 повтор=0 провалено=1"

    assert_receive {:telemetry, [:core, :outbox, :delivery], %{count: 1}, %{outcome: :failed, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :retry}}

    assert measurements.failed == 1
  end

  test "legacy %Error{} от Delivery трактуется как record-отказ", %{context: context} do
    record = append_record(context, "legacy")
    poller = start_poller({LegacyErrorDelivery, :unused}, max_attempts: 1)

    log =
      capture_module_logs(Poller, :debug, fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(record.id) == :failed
    assert attempts_of(record.id) == 1
    assert log =~ "Outbox окончательно провален"
    assert log =~ "class=record"

    assert_receive {:telemetry, [:core, :outbox, :delivery, :failure], %{count: 1}, %{class: :record}}
  end

  test "delivery вернул индекс вне пачки: ничего не помечено published", %{context: context} do
    r1 = append_record(context, "a")
    r2 = append_record(context, "b")

    delivery = Delivery.Mq.new(BadIndexWriter, :unused)
    poller = start_poller(delivery, max_attempts: 3)

    log =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert log =~ "delivery вернул индекс вне пачки"
    assert log =~ "index=2 size=2"
    assert status_of(r1.id) == :new
    assert status_of(r2.id) == :new
    assert attempts_of(r1.id) == 0
    assert attempts_of(r2.id) == 0
  end

  test "провал доставки уводит следующий цикл в backoff", %{context: context} do
    _record = append_record(context, "backoff")
    delivery = Delivery.Mq.new(MqFake.Writer, MqFake.Writer.new(fail_at: 0))

    capture_log(fn ->
      _poller =
        start_poller(delivery, max_attempts: 10, idle_min_ms: 60, poll_interval_ms: 60_000)

      assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :retry}}, 1000

      # без backoff следующий цикл шёл бы через `schedule(0)` — сразу
      refute_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, _}, 30

      assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :retry}}, 1000
    end)
  end

  test "пустой outbox → idle", %{writer: writer} do
    delivery = Delivery.Mq.new(MqFake.Writer, writer)
    poller = start_poller(delivery)

    log =
      capture_module_logs(Poller, :info, fn ->
        assert :idle = Poller.run_once(poller)
      end)

    refute log =~ "Опрос outbox: пакет"

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :idle}}

    assert measurements.batch_size == 0
    refute_received {:telemetry, [:core, :outbox, :delivery], _, _}
  end

  test "drain: два батча подряд через :tick", %{writer: writer, context: context} do
    _r1 = append_record(context, "d1")
    _r2 = append_record(context, "d2")
    delivery = Delivery.Mq.new(MqFake.Writer, writer)

    poller =
      start_poller(delivery,
        batch_size: 1,
        poll_interval_ms: 60_000,
        idle_min_ms: 60_000
      )

    send(poller, :tick)

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :processed}},
                   500

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :processed}},
                   500

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :idle}},
                   500
  end

  test "wake публикует без ожидания poll_interval", %{writer: writer, context: context} do
    record = append_record(context, "wake_me")
    delivery = Delivery.Mq.new(MqFake.Writer, writer)
    name = :"outbox-poller-wake-#{System.unique_integer([:positive])}"
    poller = start_poller(delivery, poll_interval_ms: 60_000, idle_min_ms: 60_000, name: name)

    assert :ok = Poller.wake(poller)

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :processed}},
                   500

    assert status_of(record.id) == :published
  end

  test "fail-stop transport: ошибка в середине батча не публикует хвост и не растит attempts", %{
    context: context
  } do
    r1 = append_record(context, "ok1")
    r2 = append_record(context, "fail")
    r3 = append_record(context, "tail")

    delivery = Delivery.Mq.new(MqFake.Writer, MqFake.Writer.new(fail_at: 1))
    poller = start_poller(delivery, max_attempts: 1)

    _ =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(r1.id) == :published
    assert status_of(r2.id) == :new
    assert status_of(r3.id) == :new
    assert attempts_of(r2.id) == 0
    assert attempts_of(r3.id) == 0

    assert [msg1] = MqFake.Writer.published(delivery.writer)
    assert msg1.body == Jason.encode!(%{"n" => "ok1"})

    assert_receive {:telemetry, [:core, :outbox, :delivery, :failure], %{count: 1},
                    %{class: :transport, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :retry}}

    assert measurements.published == 1
    assert measurements.retry == 2
    assert measurements.failed == 0
  end

  test "fail-stop record: голова уходит в failed, хвост остаётся в очереди", %{
    context: context
  } do
    r1 = append_record(context, "ok1")
    r2 = append_record(context, "fail")
    r3 = append_record(context, "tail")

    delivery = {FailureDelivery, %{class: :record, index: 1, code: :record_failed}}
    poller = start_poller(delivery, max_attempts: 1)

    log =
      capture_module_logs(Poller, :debug, fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(r1.id) == :published
    assert status_of(r2.id) == :failed
    assert status_of(r3.id) == :new
    assert attempts_of(r2.id) == 1
    assert attempts_of(r3.id) == 0
    assert log =~ "Outbox окончательно провален"
    assert log =~ "class=record"

    assert_receive {:telemetry, [:core, :outbox, :delivery, :failure], %{count: 1},
                    %{class: :record, topic: "products"}}

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :retry}}

    assert measurements.published == 1
    assert measurements.retry == 1
    assert measurements.failed == 1
  end

  test "fail-stop record ниже max_attempts: голова в retry, хвост не обгоняет", %{
    context: context
  } do
    r1 = append_record(context, "ok1")
    r2 = append_record(context, "fail")
    r3 = append_record(context, "tail")

    delivery = {FailureDelivery, %{class: :record, index: 1, code: :record_failed}}
    poller = start_poller(delivery, max_attempts: 3)

    _ =
      capture_log(fn ->
        assert :retry = Poller.run_once(poller)
      end)

    assert status_of(r1.id) == :published
    assert status_of(r2.id) == :new
    assert status_of(r3.id) == :new
    assert attempts_of(r2.id) == 1
    assert attempts_of(r3.id) == 0

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], measurements, %{result: :retry}}

    assert measurements.published == 1
    assert measurements.retry == 2
    assert measurements.failed == 0
  end

  test "wake coalesce: много :wake не раздувают mailbox", %{writer: writer, context: context} do
    _record = append_record(context, "slow")
    delivery = Delivery.Mq.new(SlowWriter, {writer, 80})
    poller = start_poller(delivery, poll_interval_ms: 60_000, idle_min_ms: 60_000)

    send(poller, :tick)
    Enum.each(1..50, fn _ -> send(poller, :wake) end)

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :processed}},
                   1000

    # дать flush_wakes + возможный re-arm от drained wakes
    _ = :sys.get_state(poller)
    {:message_queue_len, len} = Process.info(poller, :message_queue_len)
    assert len < 10
  end

  test "append внутри TX будит poller только после commit", %{writer: writer, context: context} do
    delivery = Delivery.Mq.new(MqFake.Writer, writer)
    _poller = start_poller(delivery, poll_interval_ms: 60_000, idle_min_ms: 60_000)

    {:ok, record} =
      Record.new(
        Outbox.Topic.new!("products"),
        Outbox.Key.new!("agg-1"),
        Outbox.Name.new!("tx_wake"),
        %{"n" => "tx_wake"}
      )

    assert {:ok, :ok} =
             TestRepo.transact(fn ->
               :ok = @repo.append([record], context)
               refute_received {:telemetry, [:core, :outbox, :poller, :cycle], _, _}
               {:ok, :ok}
             end)

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :processed}},
                   500

    assert status_of(record.id) == :published
  end

  test "exit из delivery не роняет poller и не теряет запись", %{context: context} do
    record = append_record(context, "exiting")
    delivery = Delivery.Mq.new(ExitingWriter, :unused)
    poller = start_poller(delivery)

    log =
      capture_module_logs(Poller, :error, fn ->
        assert {:error, %Error{code: :cycle_exit}} = Poller.run_once(poller)
      end)

    assert log =~ "Сбой цикла опроса outbox: exit"
    assert Process.alive?(poller)

    # Аренда снята сразу после сбоя: запись доступна следующему циклу, а не висит
    # `:in_work` до истечения lock_duration. Попытку exit не расходует.
    assert status_of(record.id) == :new
    assert attempts_of(record.id) == 0

    assert_receive {:telemetry, [:core, :outbox, :poller, :cycle], _, %{result: :error}}

    log =
      capture_module_logs(Poller, :error, fn ->
        assert {:error, %Error{code: :cycle_exit}} = Poller.run_once(poller)
      end)

    assert log =~ "Сбой цикла опроса outbox: exit"
    assert Process.alive?(poller)
  end

  test "нечитаемая строка помечается failed и не блокирует пачку", %{
    writer: writer,
    context: context
  } do
    poisoned = append_record(context, "poisoned")
    healthy = append_record(context, "healthy")

    poisoned_id = Outbox.ID.format(poisoned.id, :full)
    {1, _} = TestRepo.update_all(from(r in Schema, where: r.id == ^poisoned_id), set: [topic: ""])

    delivery = Delivery.Mq.new(MqFake.Writer, writer)
    poller = start_poller(delivery)

    log =
      capture_module_logs(Core.Outbox.Repo.Pg, :error, fn ->
        assert :processed = Poller.run_once(poller)
      end)

    assert log =~ "Outbox: строка не разобрана, помечена failed"
    assert status_of(poisoned.id) == :failed
    assert status_of(healthy.id) == :published

    errors =
      TestRepo.one(from(r in Schema, where: r.id == ^poisoned_id, select: r.errors))

    assert [%{"attempt" => 1, "message" => message}] = errors
    assert is_binary(message)
  end
end
