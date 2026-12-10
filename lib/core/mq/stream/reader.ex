# Клиент rabbitmq stream объявлен в библиотеке `optional: true`: адаптер компилируется только
# у тех потребителей, которые добавили клиента себе в `deps`. Без него модуля
# просто нет — вместо ошибки компиляции библиотеки вызов даст UndefinedFunctionError.
if Code.ensure_loaded?(RabbitMQStream.OsirisChunk) do
  defmodule Core.Mq.Stream.Reader do
    @moduledoc """
    `Mq.ReaderReliable` для RabbitMQ Stream.

    Несколько reader’ов с разными `subscriber_name` читают один stream независимо
    через `store_offset` / `query_offset` (offset_reference = subscriber_name).

    Credit — число in-flight **чанков** (не сообщений). Начальный `:credit`
    (default 2) задаёт prefetch; потолок буфера ≈ `credit` чанков. Сам буфер и учёт
    кредитов — `Mq.Stream.Buffer`: reader только выдаёт брокеру то, что тот насчитал.
    Entries хранятся сырыми; `Codec.decode` — в `get`.

    Курсор двигает не только `commit/1`: запись, которую адаптер отбросил (нечитаемая,
    чужой топик, sub-entry batching), возвращаться не будет, поэтому её offset тоже
    сохраняется — одним `store_offset` на серию дропов, когда за ними не осталось
    читаемых записей.

    Подписка устанавливается не в `init/1`, а в `handle_continue/2`: сетевые вызовы в `init`
    блокировали бы старт всего дерева супервизии (см. `docs/rules/17-otp-concurrency.md`).
    Сбой подписки не роняет процесс — он повторяет попытку с backoff от `:retry_min_ms`
    до `:retry_max_ms`. Пока подписки нет, `get` отдаёт `:empty`: подписчик читает после
    каждой заявки на готовность и каждого повтора, и ошибка на каждом чтении залила бы лог. Недоступность видна
    по `warning` самого reader'а (их частота ограничена backoff'ом) и по `subscribed?`
    в `snapshot/1` (уходит в метрику).

    `initial_offset: :stored` (default) без сохранённого offset читает stream с начала
    (`:first`): новый подписчик на живом топике получит всю его историю. `{:stored, :first | :next | :last}`
    продолжает с сохранённого offset, а без него подписывается с запасной позиции; `:stored` — синоним
    `{:stored, :first}`. Запасная позиция применяется на каждой подписке, пока offset не сохранён,
    поэтому окно потери — от старта или переподключения до первого `commit/1`; у курсора, которому
    история не нужна, его закрывает TTL потребителя. Нужен другой разовый старт — задать `:next` или
    `:last` явно.

    Неизвестная опция, отсутствие обязательной и значение не той формы — `ArgumentError` в `start_link/1`.
    """

    @behaviour Core.Mq.ReaderReliable

    use GenServer
    use Core.Options

    alias Core.Error
    alias Core.Mq
    alias Core.Mq.Message
    alias Core.Mq.Reader.Poll
    alias Core.Mq.Stream.Buffer
    alias Core.Mq.Stream.Codec
    alias Core.Result
    alias Core.Telemetry
    alias RabbitMQStream.Message.Types.DeliverData
    alias RabbitMQStream.OsirisChunk

    require Error
    require Logger

    @call_timeout 5_000

    @poll_ms 10

    @shutdown_ms 15_000

    @start_opts_schema [
      connection: [
        type: {:custom, Core.Options.Type, :module, []},
        type_doc: "`t:module/0`",
        required: true,
        doc: "Модуль соединения (`use RabbitMQStream.Connection`)."
      ],
      topic: Core.Options.Type.prim_option(Core.Mq.Topic, "Stream, который читает reader."),
      subscriber_name:
        Core.Options.Type.prim_option(Core.Mq.SubscriberName, "Имя подписчика — `offset_reference` курсора."),
      reliable?: [type: :boolean, default: true, doc: "Сохранять курсор; при `false` `commit` недоступен."],
      credit: [type: :pos_integer, default: 2, doc: "Начальный credit — число in-flight чанков."],
      initial_offset: [
        type:
          {:or,
           [
             {:in, ~w(stored first next last)a},
             {:tuple, [{:in, [:stored]}, {:in, [:first, :next, :last]}]},
             {:tuple, [{:in, [:offset]}, :non_neg_integer]}
           ]},
        type_doc:
          "`:stored`, `:first`, `:next`, `:last`, `{:stored, :first | :next | :last}` или " <>
            "`{:offset, non_neg_integer()}`",
        default: :stored,
        doc:
          "Откуда читать stream: `:stored` / `{:stored, fallback}` — с сохранённого offset, " <>
            "без него — с запасной позиции (`:first` по умолчанию)."
      ],
      retry_min_ms: [type: :pos_integer, default: 1_000, doc: "Первая пауза backoff переподписки, мс."],
      retry_max_ms: [type: :pos_integer, default: 30_000, doc: "Потолок паузы backoff переподписки, мс."],
      name: Core.Helper.StartOpts.name_option(),
      shutdown: Core.Helper.StartOpts.shutdown_option(@shutdown_ms)
    ]

    defstruct [
      :connection,
      :topic,
      :topic_name,
      :subscriber_name,
      :subscriber,
      :subscription_id,
      :conn_ref,
      :reliable?,
      :credit,
      :initial_offset,
      :retry_min_ms,
      :retry_max_ms,
      :retry_ms,
      :buffer,
      pending: nil,
      ready_request: nil,
      dropped_offset: nil,
      mismatch_logged?: false
    ]

    @type t :: GenServer.server()

    @doc """
    Спецификация ребёнка супервизора.

    `:shutdown` (default #{@shutdown_ms} мс) — запас на `terminate/2`: reader владеет
    подпиской в брокере и снимает её сам, иначе она висит до таймаута соединения.
    """
    @spec child_spec(keyword()) :: Supervisor.child_spec()

    def child_spec(opts) when is_list(opts),
      do: Core.Helper.StartOpts.child_spec(__MODULE__, opts, @start_opts_schema)

    @opts_schema @start_opts_schema
    @doc """
    Запустить reader.

    ## Опции

    #{Core.Options.docs(@opts_schema)}
    """
    @spec start_link(keyword()) :: GenServer.on_start()

    def start_link(opts) when is_list(opts) do
      GenServer.start_link(__MODULE__, opts, Keyword.take(opts, [:name]))
    end

    @doc """
    Прочитать следующее сообщение.

    С таймаутом ожидание идёт заявкой на готовность на процесс вызывающего; чужая заявка не
    перебивается — занятый слот переводит ожидание на опрос.
    """
    @impl true
    @spec get(t(), timeout()) :: {:ok, Message.t()} | :empty | {:error, Error.t()}

    def get(server, timeout \\ 0)

    def get(server, 0) do
      GenServer.call(server, :get, @call_timeout)
    end

    def get(server, timeout)
        when timeout == :infinity or (is_integer(timeout) and timeout > 0) do
      ready = fn -> GenServer.call(server, {:wait_once, self()}, @call_timeout) end

      Poll.await_empty(fn -> get(server, 0) end, ready, timeout, @poll_ms)
    end

    @doc "Зафиксировать offset текущего сообщения."
    @impl true
    @spec commit(t()) :: Result.unit()

    def commit(server) do
      GenServer.call(server, :commit, @call_timeout)
    end

    @doc """
    Заявка на готовность (`Core.Mq.ReaderReliable`): `{:mq_ready, ref}` процессу `pid`, когда в
    буфере появится запись или сообщение в работе; сразу, если они уже есть.
    """
    @impl true
    @spec notify_when_ready(t(), pid()) :: Result.t(reference())

    def notify_when_ready(server, pid) when is_pid(pid) do
      GenServer.call(server, {:notify_when_ready, pid}, @call_timeout)
    end

    @doc """
    Состояние буфера и курсора reader: диагностика и разбор.

    Общие gauge'и `Core.Mq.PromEx` читает из `snapshot/1`; `info/1` как источник метрик устарел.
    `pending_ts` — timestamp чанка сообщения в `pending`: мс Unix-времени по часам ноды брокера на
    момент записи чанка; `nil` без `pending`.
    """
    @deprecated "Как источник метрик используйте snapshot/1"
    @spec info(t()) :: %{
            buffer_len: non_neg_integer(),
            chunk_remaining: non_neg_integer(),
            dropped_offset: non_neg_integer() | nil,
            pending?: boolean(),
            pending_ts: integer() | nil,
            subscribed?: boolean(),
            topic: String.t()
          }

    def info(server) do
      GenServer.call(server, :info, @call_timeout)
    end

    @doc """
    Снимок состояния reader'а (`Core.Mq.ReaderReliable.snapshot/1`).

    Возраст сообщения в работе считается здесь, по часам ноды: `pending_ts` ставит брокер при
    записи чанка, и расхождение часов в минус обрезается до нуля. `details` несёт накопленный
    `dropped_offset`.
    """
    @impl true
    @spec snapshot(t()) :: Core.Mq.ReaderReliable.snapshot()

    def snapshot(server), do: GenServer.call(server, :snapshot, @call_timeout)

    @doc false
    @impl true
    @spec init(keyword()) :: {:ok, %__MODULE__{}, {:continue, :subscribe}}

    def init(opts) do
      # Подписка в брокере — внешний ресурс: без trap_exit штатная остановка
      # супервизором не вызывает terminate/2, и подписка остаётся висеть.
      Process.flag(:trap_exit, true)

      {:ok, build_state(opts), {:continue, :subscribe}}
    end

    @doc false
    @impl true
    def handle_continue(:subscribe, state) do
      {:noreply, subscribe(state)}
    end

    @doc false
    @impl true
    def handle_call(:get, _from, %__MODULE__{subscription_id: nil} = state) do
      {:reply, :empty, state}
    end

    def handle_call(:get, _from, state) do
      case pop_message(state) do
        {:ok, message, state} -> {:reply, {:ok, message}, state}
        {:empty, state} -> {:reply, :empty, flush_dropped(state)}
      end
    end

    def handle_call({:notify_when_ready, pid}, _from, state) do
      ref = make_ref()
      {:reply, {:ok, ref}, notify_if_ready(%{state | ready_request: {pid, ref}})}
    end

    def handle_call({:wait_once, pid}, _from, state) do
      case reserve(state, pid) do
        {:ok, ref, state} -> {:reply, {:ok, ref}, notify_if_ready(state)}
        {:error, :busy} -> {:reply, {:error, :busy}, state}
      end
    end

    def handle_call(:info, _from, state) do
      info = %{
        buffer_len: Buffer.len(state.buffer),
        chunk_remaining: Buffer.remaining(state.buffer),
        dropped_offset: state.dropped_offset,
        pending?: not is_nil(state.pending),
        pending_ts: pending_ts(state.pending),
        subscribed?: not is_nil(state.subscription_id),
        topic: state.topic_name
      }

      {:reply, info, state}
    end

    def handle_call(:snapshot, _from, state) do
      {:reply, snapshot_of(state), state}
    end

    def handle_call(:commit, _from, %{reliable?: false} = state) do
      {:reply,
       {:error,
        Error.app(
          code: :not_reliable,
          ns: :mq,
          message: "Reader не в reliable-режиме"
        )}, state}
    end

    def handle_call(:commit, _from, %{pending: nil} = state) do
      {:reply,
       {:error,
        Error.app(
          code: :nothing_to_commit,
          ns: :mq,
          message: "Нет сообщения для commit"
        )}, state}
    end

    # `store_offset` в клиенте — `GenServer.cast`: подтверждения сохранения нет, и обрыв
    # соединения виден только как exit по таймауту. Потеря offset безопасна (сообщение
    # переедет повторно), а вот падение reader'а на ней — нет.
    def handle_call(:commit, _from, %{pending: {offset, _ts, _message}} = state) do
      case store_offset(state, offset) do
        :ok -> {:reply, :ok, %{state | pending: nil, dropped_offset: nil}}
        {:error, %Error{} = error} -> {:reply, {:error, error}, state}
      end
    end

    @doc false
    @impl true
    def handle_info(:resubscribe, state) do
      {:noreply, subscribe(state)}
    end

    # Чанк, пришедший без подписки (её потеряли между отправкой и доставкой), потреблять
    # некому: `get` отдаёт `:empty`, а переподписка сбросит буфер. В метрику доставленного
    # он тоже не идёт — прочитан он не будет.
    def handle_info({:deliver, %DeliverData{}}, %__MODULE__{subscription_id: nil} = state) do
      {:noreply, state}
    end

    def handle_info(
          {:deliver, %DeliverData{osiris_chunk: %OsirisChunk{num_records: n, num_entries: n} = chunk}},
          state
        ) do
      emit_deliver(state.topic_name, chunk.num_entries)

      entries =
        chunk.data_entries
        |> List.wrap()
        |> Enum.with_index(fn entry, idx -> {chunk.chunk_id + idx, chunk.timestamp, entry} end)

      {:noreply, put_chunk(state, entries)}
    end

    # Offset записи считается как `chunk_id + idx`, и это верно, только пока entry несёт
    # ровно одну запись. При sub-entry batching (`num_records > num_entries`) клиент entry
    # не распаковывает, и `store_offset` коммитил бы чужой offset. Такой чанк дропается
    # целиком: молча разъехавшийся курсор хуже потерянных сообщений.
    def handle_info({:deliver, %DeliverData{osiris_chunk: %OsirisChunk{} = chunk}}, state) do
      emit_deliver(state.topic_name, chunk.num_entries)

      Logger.error(
        "stream reader: чанк с sub-entry batching пропущен, offset'ы не восстановимы: " <>
          "topic=#{state.topic_name} num_entries=#{chunk.num_entries} " <>
          "num_records=#{chunk.num_records}"
      )

      emit_decode_drop(state.topic_name, chunk.num_entries)

      {:noreply, put_chunk(state, [])}
    end

    # `subscription_id` действителен только в рамках выдавшего его соединения: без этой
    # ветки после рестарта `Stream.Connection` подписка мертва навсегда, а `info/1`
    # продолжает отдавать `subscribed?: true` — алерт молчит.
    def handle_info({:DOWN, ref, :process, _pid, reason}, %__MODULE__{conn_ref: ref} = state) do
      {:noreply, schedule_resubscribe(%{state | conn_ref: nil}, {:connection_down, reason})}
    end

    def handle_info(_other, state), do: {:noreply, state}

    @doc false
    @impl true
    def terminate(_reason, %{subscription_id: nil}), do: :ok

    # Накопленный дроп сохраняется здесь же: иначе штатная остановка отдаёт его назад
    # брокеру, и хвост нечитаемых записей перебирается заново на следующем старте.
    def terminate(_reason, %{connection: conn, subscription_id: id} = state) do
      _ = flush_dropped(state)
      _ = conn.unsubscribe(id)
      :ok
    end

    # ---

    defp build_state(opts) do
      retry_min_ms = Keyword.fetch!(opts, :retry_min_ms)
      topic = Keyword.fetch!(opts, :topic)
      subscriber_name = Keyword.fetch!(opts, :subscriber_name)

      %__MODULE__{
        connection: Keyword.fetch!(opts, :connection),
        topic: topic,
        topic_name: Mq.Topic.value(topic),
        subscriber_name: subscriber_name,
        subscriber: Mq.SubscriberName.value(subscriber_name),
        subscription_id: nil,
        conn_ref: nil,
        reliable?: Keyword.fetch!(opts, :reliable?),
        credit: Keyword.fetch!(opts, :credit),
        initial_offset: Keyword.fetch!(opts, :initial_offset),
        retry_min_ms: retry_min_ms,
        retry_max_ms: Keyword.fetch!(opts, :retry_max_ms),
        retry_ms: retry_min_ms,
        buffer: Buffer.new()
      }
    end

    defp subscribe(%__MODULE__{} = state) do
      case try_subscribe(state) do
        {:ok, subscription_id} ->
          Logger.info("stream reader подписан: topic=#{state.topic_name} subscriber=#{state.subscriber}")

          state =
            state
            |> reset_stream_state()
            |> remonitor()

          %{state | subscription_id: subscription_id, retry_ms: state.retry_min_ms}

        {:error, reason} ->
          schedule_resubscribe(state, reason)
      end
    end

    # Буфер, счётчики чанков и `pending` принадлежат конкретной подписке: перенос их в
    # новую даёт дубли (записи придут заново от сохранённого offset) и дрейф кредитов —
    # `grant_credit` начал бы выдавать кредиты по учёту предыдущей подписки.
    defp reset_stream_state(%__MODULE__{} = state) do
      %{
        state
        | subscription_id: nil,
          buffer: Buffer.new(),
          pending: nil,
          dropped_offset: nil,
          mismatch_logged?: false
      }
    end

    defp remonitor(%__MODULE__{conn_ref: ref} = state) do
      if is_reference(ref),
        do: Process.demonitor(ref, [:flush])

      case GenServer.whereis(state.connection) do
        nil -> %{state | conn_ref: nil}
        pid -> %{state | conn_ref: Process.monitor(pid)}
      end
    end

    defp pending_ts(nil), do: nil
    defp pending_ts({_offset, ts, _message}), do: ts

    defp snapshot_of(state) do
      %{
        topic: state.topic_name,
        buffer_len: Buffer.len(state.buffer),
        chunk_remaining: Buffer.remaining(state.buffer),
        pending?: not is_nil(state.pending),
        pending_age_seconds: pending_age_seconds(state.pending),
        subscribed?: not is_nil(state.subscription_id),
        details: %{dropped_offset: state.dropped_offset}
      }
    end

    defp pending_age_seconds(nil), do: 0

    defp pending_age_seconds({_offset, ts, _message}) when is_integer(ts),
      do: max(System.os_time(:millisecond) - ts, 0) / 1_000

    defp store_offset(state, offset) do
      state.connection.store_offset(state.topic_name, state.subscriber, offset)
      :ok
    catch
      :exit, reason ->
        Logger.warning(
          "stream reader: commit не доставлен topic=#{state.topic_name} " <>
            "subscriber=#{state.subscriber} reason=#{inspect(reason)}"
        )

        {:error,
         Error.app(
           code: :commit_failed,
           ns: :mq,
           message: "Не удалось сохранить offset",
           detail: reason
         )}
    end

    # `connect/0` идемпотентен (открытое соединение отвечает `:ok` сразу) и обязателен для
    # `lazy: true`: такое соединение само не подключается, а буферизует запросы до таймаута.
    #
    # Недоступный брокер приходит не как `{:error, _}`, а как exit по таймауту
    # `GenServer.call` к процессу соединения — иначе ретраи бы не сработали.
    defp try_subscribe(%__MODULE__{} = state) do
      conn_pid = GenServer.whereis(state.connection)

      with :ok <- state.connection.connect(),
           :ok <- ensure_stream(state.connection, state.topic_name),
           offset <- resolve_offset(state, state.initial_offset),
           {:ok, id} <- state.connection.subscribe(state.topic_name, self(), offset, state.credit),
           do: Mq.Stream.accept_id_or_restart(conn_pid, :subscription, id)
    catch
      :exit, reason -> {:error, {:exit, reason}}
    end

    defp schedule_resubscribe(%__MODULE__{} = state, reason) do
      Logger.warning(
        "stream reader: подписка не удалась topic=#{state.topic_name} " <>
          "subscriber=#{state.subscriber} reason=#{inspect(reason)} retry_in=#{state.retry_ms}ms"
      )

      Process.send_after(self(), :resubscribe, state.retry_ms)

      %{reset_stream_state(state) | retry_ms: next_retry_ms(state)}
    end

    defp next_retry_ms(%__MODULE__{retry_ms: retry_ms, retry_max_ms: max_ms}) do
      min(retry_ms * 2, max_ms)
    end

    defp emit_deliver(topic, entries) do
      :telemetry.execute(
        Telemetry.event([:mq, :stream, :deliver]),
        %{entries: entries},
        %{topic: topic}
      )
    end

    defp put_chunk(state, entries) do
      {buffer, credits} = Buffer.put_chunk(state.buffer, entries)

      notify_if_ready(grant_credits(%{state | buffer: buffer}, credits))
    end

    defp notify_if_ready(%__MODULE__{ready_request: {pid, ref}} = state) do
      if ready?(state) do
        send(pid, {:mq_ready, ref})
        %{state | ready_request: nil}
      else
        state
      end
    end

    defp notify_if_ready(state), do: state

    # Занятый слот чужой живой заявки не перебивается: ожидание вызывающего переходит на опрос.
    defp reserve(%__MODULE__{ready_request: nil} = state, pid) do
      ref = make_ref()
      {:ok, ref, %{state | ready_request: {pid, ref}}}
    end

    defp reserve(%__MODULE__{ready_request: {owner, _ref}} = state, pid) do
      if Process.alive?(owner),
        do: {:error, :busy},
        else: reserve(%{state | ready_request: nil}, pid)
    end

    defp ready?(%__MODULE__{subscription_id: nil}), do: false
    defp ready?(%__MODULE__{pending: nil, buffer: buffer}), do: Buffer.len(buffer) > 0
    defp ready?(_state), do: true

    defp pop_message(%{reliable?: true, pending: {_, _, message}} = state) do
      {:ok, message, state}
    end

    defp pop_message(state) do
      case take_entry(state) do
        :empty ->
          {:empty, state}

        {:ok, {offset, ts, data}, state} ->
          yield_or_skip(state, offset, ts, data)
      end
    end

    defp yield_or_skip(state, offset, ts, data) do
      case decode_entry(state, data) do
        {:ok, message} ->
          hold_if_reliable(state, offset, ts, %{message | position: %Mq.Position{partition: nil, offset: offset}})

        {:drop, state} ->
          state
          |> commit_dropped(offset)
          |> pop_message()
      end
    end

    # Отброшенная запись не вернётся: повтор даст тот же дроп. Без сохранения её offset
    # курсор остаётся позади, и если валидных записей за ней не окажется, после рестарта
    # reader переберёт и отбросит тот же хвост заново. Пишется он не сразу: чанк из
    # полусотни нечитаемых записей дал бы полсотни cast'ов, а на оборванном соединении —
    # столько же `warning` из `store_offset/4`. Копится последний offset серии.
    defp commit_dropped(%{reliable?: true} = state, offset) do
      %{state | dropped_offset: offset}
    end

    defp commit_dropped(state, _offset), do: state

    # Серия дропов сохраняется одним вызовом — когда за ней не осталось читаемых записей.
    # `commit/1` подписчика её перекрывает: его offset всегда выше.
    defp flush_dropped(%{reliable?: true, dropped_offset: offset} = state)
         when is_integer(offset) do
      _ = store_offset(state, offset)

      %{state | dropped_offset: nil}
    end

    defp flush_dropped(state), do: state

    defp hold_if_reliable(%{reliable?: true} = state, offset, ts, message) do
      {:ok, message, %{state | pending: {offset, ts, message}}}
    end

    defp hold_if_reliable(state, _offset, _ts, message) do
      {:ok, message, state}
    end

    defp take_entry(state) do
      case Buffer.take(state.buffer) do
        {:empty, _buffer} ->
          :empty

        {:ok, entry, buffer, credits} ->
          {:ok, entry, grant_credits(%{state | buffer: buffer}, credits)}
      end
    end

    defp decode_entry(state, data) when is_binary(data) do
      case Codec.decode(data) do
        {:ok, message} -> ensure_topic(state, message)
        {:error, _} -> {:drop, drop(state)}
      end
    end

    # Топик в конверте пишет продюсер, а позицию записи в потоке задаёт подписка: запись
    # с чужим топиком ушла бы в handler как своя. Адаптер не отдаёт наверх то, чью
    # принадлежность не может подтвердить, — дроп, как у нечитаемой записи.
    defp ensure_topic(%{topic_name: topic} = state, %Message{topic: envelope_topic} = message) do
      case Mq.Topic.value(envelope_topic) do
        ^topic -> {:ok, message}
        other -> {:drop, drop(log_mismatch(state, other))}
      end
    end

    # Чужой топик в конверте — состояние мисконфигурации, а не разовое событие: поток
    # таких записей залил бы лог на полной скорости чтения. Пишется первая запись на
    # подписку, дальше о них говорит только `decode_drop`.
    defp log_mismatch(%{mismatch_logged?: true} = state, _other), do: state

    defp log_mismatch(state, other) do
      Logger.warning(
        "stream reader: topic конверта не совпадает с подпиской, записи пропускаются: " <>
          "topic=#{state.topic_name} конверт=#{other}"
      )

      %{state | mismatch_logged?: true}
    end

    defp drop(state) do
      emit_decode_drop(state.topic_name, 1)
      state
    end

    defp emit_decode_drop(topic, count) do
      :telemetry.execute(
        Telemetry.event([:mq, :stream, :decode_drop]),
        %{count: count},
        %{topic: topic}
      )
    end

    defp grant_credits(state, 0), do: state

    # Последний элемент чанка может быть выбран уже после потери подписки: `credit/3`
    # объявлен с guard'ом `is_integer(subscription_id)` и уронил бы reader.
    defp grant_credits(%{subscription_id: nil} = state, _credits), do: state

    defp grant_credits(%{connection: conn, subscription_id: id} = state, credits) do
      _ = conn.credit(id, credits)
      state
    end

    defp ensure_stream(conn, topic) do
      case conn.create_stream(topic) do
        :ok -> :ok
        {:error, :stream_already_exists} -> :ok
        {:error, _} = err -> err
      end
    end

    defp resolve_offset(state, :stored), do: resolve_offset(state, {:stored, :first})

    defp resolve_offset(state, {:stored, fallback}) do
      case state.connection.query_offset(state.topic_name, state.subscriber) do
        {:ok, offset} -> {:offset, offset + 1}
        {:error, _} -> fallback
      end
    end

    defp resolve_offset(_state, :first), do: :first
    defp resolve_offset(_state, :next), do: :next
    defp resolve_offset(_state, :last), do: :last
    defp resolve_offset(_state, {:offset, _} = offset), do: offset
  end
end
