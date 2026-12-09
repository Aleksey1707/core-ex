defmodule ProjectIngest.Source.Parser do
  @moduledoc """
  Разбор формата внешней системы: JSON-объект `{"order_id": "<uuid>", "item": "<name>"}`.

  Успех — доменные `Order.ID` и `Order.Item`: дальше решение принимает usecase контекста, а не
  вход. Неразбираемое тело — `{:reject, error}` каталога `ProjectIngest.Errors`; повтор такое
  сообщение не починит. Detail называет поле, но не значение: тело источника может содержать
  персональные данные.
  """

  alias Core.Error
  alias Core.Mq.Message
  alias Project.Domain.Orders.Order
  alias ProjectIngest.Errors

  @typedoc "Разобранная запись: доменный идентификатор заказа и позиция."
  @type parsed :: {Order.ID.t(), Order.Item.t()}

  @doc "Разобрать запись источника; повтор неисправимых ошибок — `{:reject, _}`."
  @spec from_message(Message.t()) :: {:ok, parsed()} | {:reject, Error.t()}

  def from_message(%Message{body: nil}), do: reject(:unknown_format, %{reason: :empty_body})

  def from_message(%Message{body: body}) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{} = record} -> record(record)
      {:ok, _other} -> reject(:unknown_format, %{reason: :not_object})
      {:error, _error} -> reject(:unknown_format, %{reason: :not_json})
    end
  end

  # ---

  defp record(map) do
    with {:ok, id} <- field(map, "order_id", &Order.ID.new/1),
         {:ok, item} <- field(map, "item", &Order.Item.new/1) do
      {:ok, {id, item}}
    end
  end

  defp field(map, name, parse) do
    case parse.(Map.get(map, name)) do
      {:ok, value} -> {:ok, value}
      {:error, %Error{}} -> reject(:invalid_record, %{field: name})
    end
  end

  defp reject(code, detail), do: {:reject, Errors.domain(__MODULE__, code, detail)}
end
