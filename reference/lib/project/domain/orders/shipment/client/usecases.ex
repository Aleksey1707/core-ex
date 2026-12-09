defmodule Project.Domain.Orders.Shipment.Client.Usecases do
  @moduledoc """
  Usecases реакции: завести отгрузку по событию заказа и прочитать её.

  Идентификатор отгрузки — идентификатор заказа, поэтому повторная доставка `order.placed`
  находит уже заведённую строку и не создаёт вторую: реакция идемпотентна.
  """

  alias Core.Context
  alias Core.Error
  alias Core.Helper.Transact
  alias Core.Prim
  alias Core.Result
  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Shipment
  alias Project.Infra.DAO

  require Core.Config

  @repo Core.Config.repo!(Shipment.Repo)
  @read_repo Core.Config.repo!(Shipment.ReadRepo)

  @typedoc "Исход заведения: `:exists` — отгрузка уже была заведена повтором."
  @type created :: Shipment.t() | :exists

  @doc "Завести отгрузку по заказу; повторный вызов возвращает `:exists`."
  @spec create_from_order(Order.ID.t(), Order.Item.t(), Context.t()) :: Result.t(created())

  def create_from_order(%Order.ID{} = order_id, %Order.Item{} = item, %Context{} = context) do
    id = Shipment.ID.new!(Prim.unwrap(order_id))

    Transact.run(DAO, fn ->
      case @repo.get(id, :current, context) do
        {:ok, %Shipment{}} ->
          {:ok, :exists}

        {:error, %Error{code: :not_found}} ->
          shipment = %Shipment{id: id, version: Version.new(), order_id: order_id, item: item, status: :pending}
          @repo.insert(shipment, context)

        {:error, _} = error ->
          error
      end
    end)
  end

  @doc "Прочитать отгрузку по идентификатору заказа."
  @spec get_by_order(Order.ID.t(), Context.t()) :: Result.t(Shipment.View.t())

  def get_by_order(%Order.ID{} = order_id, %Context{} = context) do
    id = Shipment.ID.new!(Prim.unwrap(order_id))
    @read_repo.get(id, :current, context)
  end
end
