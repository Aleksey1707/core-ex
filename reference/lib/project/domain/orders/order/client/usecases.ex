defmodule Project.Domain.Orders.Order.Client.Usecases do
  @moduledoc """
  Usecases клиента заказов: оформить заказ, сменить позицию и прочитать его представление.

  Команда идёт процессом агрегата (`Order.Process.execute/6`) — одной транзакцией с повтором после
  отказа хранилища; своей обёртки повтора у usecase нет. После commit usecase по `wait:` ждёт
  проекцию через `Order.Projection.awaited/3`, чтобы вызывающий прочитал read-модель. Проекцию
  `Index`
  не ждёт ни одна команда: её read-модель кешируется, а инвалидатор сам дожидается проекции.
  """

  alias Core.Context
  alias Core.Es
  alias Core.Result
  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Order.Cmd
  alias Project.Domain.Orders.Values.ActorID

  require Core.Config

  use Core.Options

  @read_repo Core.Config.repo!(Order.ReadRepo)

  @opts_schema [wait: Core.Es.Projection.wait_option()]
  @doc """
  Оформить заказ.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec place(Order.ID.t(), Order.Item.t(), Context.t(), keyword()) ::
          Result.t({Core.Es.Projection.awaited(), Order.ID.t(), Version.t() | nil})

  def place(%Order.ID{} = id, %Order.Item{} = item, %Context{} = context, opts \\ []) do
    command = %Cmd.Place{item: item, by: ActorID.new(), at: Es.Event.At.now!()}

    with {:ok, version} <- Order.Process.execute(id, :current, command, context),
         awaited = Order.Projection.awaited(Order, id, Keyword.fetch!(opts, :wait)),
         do: {:ok, {awaited, id, version}}
  end

  @opts_schema [wait: Core.Es.Projection.wait_option()]
  @doc """
  Сменить позицию заказа.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec change_item(Order.ID.t(), Order.Item.t(), Context.t(), keyword()) ::
          Result.t({Core.Es.Projection.awaited(), Order.ID.t(), Version.t() | nil})

  def change_item(%Order.ID{} = id, %Order.Item{} = item, %Context{} = context, opts \\ []) do
    command = %Cmd.ChangeItem{item: item, by: ActorID.new(), at: Es.Event.At.now!()}

    with {:ok, version} <- Order.Process.execute(id, :current, command, context),
         awaited = Order.Projection.awaited(Order, id, Keyword.fetch!(opts, :wait)),
         do: {:ok, {awaited, id, version}}
  end

  @doc "Прочитать представление заказа через read-репозиторий."
  @spec get(Order.ID.t(), Context.t()) :: Result.t(Order.View.t())

  def get(%Order.ID{} = id, %Context{} = context), do: @read_repo.get(id, :current, context)
end
