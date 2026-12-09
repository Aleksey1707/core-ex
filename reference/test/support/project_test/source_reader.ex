defmodule ProjectTest.SourceReader do
  @moduledoc """
  `Core.Mq.ReaderReliable` поверх очереди в процессе — fake-источник внешней системы для check и
  тестов reference.

  `get/2` без `commit/1` повторно отдаёт то же сообщение, как надёжное чтение брокера. Интервал
  опроса — минута: сценарии читают явным `run_once/1`, и фоновая пачка не обгоняет проверку.
  Заявку на готовность читатель не поддерживает по той же причине.
  """

  @behaviour Core.Mq.ReaderReliable

  use GenServer

  alias Core.Mq.Message

  @poll_interval_ms 60_000

  @doc "Спецификация ребёнка: очередь под именем `name:`; остальные опции дерева не нужны."
  @spec child_spec(keyword()) :: Supervisor.child_spec()

  def child_spec(opts) when is_list(opts),
    do: %{id: Keyword.fetch!(opts, :name), start: {__MODULE__, :start_link, [opts]}}

  @doc "Запустить очередь под именем `name:`."
  @spec start_link(keyword()) :: GenServer.on_start()

  def start_link(opts) when is_list(opts), do: GenServer.start_link(__MODULE__, [], name: Keyword.fetch!(opts, :name))

  @doc "Положить сообщение в конец очереди."
  @spec push(GenServer.server(), Message.t()) :: :ok

  def push(reader, %Message{} = message), do: GenServer.call(reader, {:push, message})

  @doc "Очистить очередь: тесты не делят состояние между собой."
  @spec clear(GenServer.server()) :: :ok

  def clear(reader), do: GenServer.call(reader, :clear)

  @doc "Сколько сообщений ждёт чтения."
  @spec pending(GenServer.server()) :: non_neg_integer()

  def pending(reader), do: GenServer.call(reader, :pending)

  @impl true
  def get(reader, 0), do: GenServer.call(reader, :get)

  def get(reader, timeout) when timeout == :infinity or (is_integer(timeout) and timeout > 0) do
    deadline = if timeout == :infinity, do: :infinity, else: System.monotonic_time(:millisecond) + timeout
    wait(reader, deadline)
  end

  @impl true
  def commit(reader), do: GenServer.call(reader, :commit)

  @doc "Интервал опроса подписчика без `poll_interval_ms:`."
  @impl true
  def default_poll_interval_ms, do: @poll_interval_ms

  @impl true
  def init(messages), do: {:ok, messages}

  @impl true
  def handle_call({:push, message}, _from, messages), do: {:reply, :ok, messages ++ [message]}

  def handle_call(:clear, _from, _messages), do: {:reply, :ok, []}

  def handle_call(:pending, _from, messages), do: {:reply, length(messages), messages}

  def handle_call(:get, _from, []), do: {:reply, :empty, []}

  def handle_call(:get, _from, [message | _] = messages), do: {:reply, {:ok, message}, messages}

  def handle_call(:commit, _from, []), do: {:reply, :ok, []}

  def handle_call(:commit, _from, [_committed | rest]), do: {:reply, :ok, rest}

  # ---

  defp wait(reader, deadline) do
    case get(reader, 0) do
      :empty ->
        if deadline != :infinity and System.monotonic_time(:millisecond) >= deadline,
          do: :empty,
          else: sleep_and_wait(reader, deadline)

      result ->
        result
    end
  end

  defp sleep_and_wait(reader, deadline) do
    Process.sleep(10)
    wait(reader, deadline)
  end
end
