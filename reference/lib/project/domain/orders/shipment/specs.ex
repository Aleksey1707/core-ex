defmodule Project.Domain.Orders.Shipment.Specs do
  @moduledoc "Канонические фрагменты запросов отгрузки: общие для write- и read-репозитория."

  import Ecto.Query, only: [dynamic: 2, from: 2]

  alias Project.Codec.Internal, as: InCodec
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Shipment

  @doc "Канонический запрос по таблице отгрузок."
  @spec base_query() :: Ecto.Query.t()

  def base_query, do: from(shipment in Shipment.Schema, select: shipment)

  @doc "Предикат отгрузки по идентификатору заказа."
  @spec by_order_id(Order.ID.t()) :: Ecto.Query.dynamic_expr()

  def by_order_id(%Order.ID{} = order_id) do
    dynamic([shipment], shipment.order_id == ^InCodec.dump(order_id))
  end
end
