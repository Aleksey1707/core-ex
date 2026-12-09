defmodule ProjectTest.OutboxWriter do
  @moduledoc """
  `Core.Mq.Writer` без брокера для runtime-проверки failover outbox.

  Опубликованную пачку writer отправляет владельцу (`owner:`) сообщением
  `{:outbox_published, ProjectTest.OutboxWriter, messages}` и отвечает `:ok`: порядок
  сообщений — порядок вызовов `put_many/2` поллера, живой брокер не нужен.

  `delay_ms:` задерживает ответ на `put_many/2`: сценарий failover успевает остановить
  «старого владельца», пока его поллер ждёт подтверждения пачки, и старый писатель
  не забирает очередь целиком.
  """

  @behaviour Core.Mq.Writer

  use GenServer

  alias Core.Mq.Message

  @doc "Ребёнок дерева: процесс под именем `name:`, публикации уходят `owner:`."
  @spec child_spec(keyword()) :: Supervisor.child_spec()

  def child_spec(opts) when is_list(opts),
    do: %{id: Keyword.fetch!(opts, :name), start: {__MODULE__, :start_link, [opts]}}

  @doc "Запустить writer под именем `name:`."
  @spec start_link(keyword()) :: GenServer.on_start()

  def start_link(opts) when is_list(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.fetch!(opts, :name))
  end

  @doc false
  @impl true
  def init(opts) when is_list(opts) do
    {:ok, %{owner: Keyword.fetch!(opts, :owner), delay_ms: Keyword.get(opts, :delay_ms, 0)}}
  end

  @doc false
  @impl true
  def put(name, %Message{} = message) when is_atom(name) do
    case put_many(name, [message]) do
      :ok -> :ok
      {:error, _index, error} -> {:error, error}
    end
  end

  @doc false
  @impl true
  def put_many(name, messages) when is_atom(name) and is_list(messages) do
    GenServer.call(name, {:put_many, messages})
  end

  @doc false
  @impl true
  def handle_call({:put_many, messages}, _from, %{owner: owner, delay_ms: delay_ms} = state) do
    send(owner, {:outbox_published, __MODULE__, messages})
    if delay_ms > 0, do: Process.sleep(delay_ms)
    {:reply, :ok, state}
  end
end
