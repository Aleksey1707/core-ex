defmodule Project.Domain.Orders.Order.Client.Usecases do
  @moduledoc """
  Usecases клиента заказов: оформить заказ, сменить позицию и прочитать его представление.

  Команда идёт процессом агрегата (`Order.Process.execute/6`) — одной транзакцией с повтором после
  отказа хранилища; своей обёртки повтора у usecase нет. После commit usecase по `wait:` ждёт
  проекцию `Order.Projection`, чтобы вызывающий прочитал read-модель. Проекцию `Index`
  не ждёт ни одна команда: её read-модель кешируется, а инвалидатор сам дожидается проекции.
  """

  alias Core.Context
  alias Core.Error
  alias Core.Es
  alias Core.Result
  alias Core.Version
  alias Project.Domain.Orders.ActorID
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Cmd

  require Core.Config

  use Core.Options

  @read_repo Core.Config.repo!(Order.ReadRepo)

  @typedoc "Исход ожидания проекции: `:projected` — дождались, `:accepted` — не ждали или не дождались."
  @type awaited :: :projected | :accepted

  @opts_schema [wait: Core.Es.Projection.wait_option()]
  @doc """
  Оформить заказ.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec place(Order.ID.t(), Order.Item.t(), Context.t(), keyword()) ::
          Result.t({awaited(), Order.ID.t(), Version.t() | nil})

  def place(%Order.ID{} = id, %Order.Item{} = item, %Context{} = context, opts \\ []) do
    command = %Cmd.Place{item: item, by: ActorID.new(), at: Es.Event.At.now!()}

    with {:ok, version} <- Order.Process.execute(id, :current, command, context),
         do: {:ok, {awaited(id, Keyword.fetch!(opts, :wait)), id, version}}
  end

  @opts_schema [wait: Core.Es.Projection.wait_option()]
  @doc """
  Сменить позицию заказа.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec change_item(Order.ID.t(), Order.Item.t(), Context.t(), keyword()) ::
          Result.t({awaited(), Order.ID.t(), Version.t() | nil})

  def change_item(%Order.ID{} = id, %Order.Item{} = item, %Context{} = context, opts \\ []) do
    command = %Cmd.ChangeItem{item: item, by: ActorID.new(), at: Es.Event.At.now!()}

    with {:ok, version} <- Order.Process.execute(id, :current, command, context),
         do: {:ok, {awaited(id, Keyword.fetch!(opts, :wait)), id, version}}
  end

  @doc "Прочитать представление заказа через read-репозиторий."
  @spec get(Order.ID.t(), Context.t()) :: Result.t(Order.View.t())

  def get(%Order.ID{} = id, %Context{} = context), do: @read_repo.get(id, :current, context)

  # ---

  defp awaited(%Order.ID{}, :none), do: :accepted

  defp awaited(%Order.ID{} = id, timeout) when is_integer(timeout) do
    case Order.Projection.await(Order, id, timeout) do
      :ok -> :projected
      {:error, %Error{code: code}} when code in ~w(projection_timeout projection_rebuilding)a -> :accepted
    end
  end
end
