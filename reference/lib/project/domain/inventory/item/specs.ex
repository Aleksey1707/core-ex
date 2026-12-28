defmodule Project.Domain.Inventory.Item.Specs do
  @moduledoc "Канонические фрагменты запросов позиции: общие для write- и read-репозитория."

  import Ecto.Query, only: [dynamic: 2, from: 2]

  alias Project.Codec.Internal, as: InCodec
  alias Project.Domain.Inventory.Item

  @doc "Канонический запрос по таблице позиций."
  @spec base_query() :: Ecto.Query.t()

  def base_query, do: from(item in Item.Schema, select: item)

  @doc "Предикат позиции по названию."
  @spec by_name(Item.Name.t()) :: Ecto.Query.dynamic_expr()

  def by_name(%Item.Name{} = name) do
    dynamic([item], item.name == ^InCodec.dump(name))
  end
end
