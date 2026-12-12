defmodule ProjectIngest.Source.ParserTest do
  @moduledoc """
  Разбор формата внешней системы: доменные значения из JSON-объекта или отказ каталога входа.

  Отказ называет поле, но не значение: тело чужой записи может содержать персональные данные.
  """

  use ExUnit.Case,
    async: true

  alias Core.Error
  alias Core.Mq
  alias Core.Prim
  alias Project.Domain.Orders.Order
  alias ProjectIngest.Source.Parser

  test "валидная запись становится доменными ID и позицией" do
    id = Order.ID.new()
    body = Jason.encode!(%{"order_id" => Prim.unwrap(id), "item" => "Виджет"})

    assert {:ok, {parsed_id, parsed_item}} = Parser.from_message(message(body))
    assert Prim.unwrap(parsed_id) == Prim.unwrap(id)
    assert Order.Item.value(parsed_item) == "Виджет"
  end

  test "тело не JSON — :unknown_format, без тела в detail" do
    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :unknown_format} = error} =
             Parser.from_message(message("не json"))

    refute inspect(error) =~ "не json"
  end

  test "JSON не объект — :unknown_format" do
    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :unknown_format}} =
             Parser.from_message(message("[1,2]"))
  end

  test "пустое тело — :unknown_format" do
    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :unknown_format}} =
             Parser.from_message(message(nil))
  end

  test "нет поля записи — :invalid_record, detail называет поле, а не значение" do
    body = Jason.encode!(%{"order_id" => Prim.unwrap(Order.ID.new())})

    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :invalid_record} = error} =
             Parser.from_message(message(body))

    assert error.detail == %{field: "item"}
  end

  test "невалидный UUID — :invalid_record" do
    body = Jason.encode!(%{"order_id" => "not-a-uuid", "item" => "Виджет"})

    assert {:reject, %Error{kind: :domain, ns: :ingest, code: :invalid_record} = error} =
             Parser.from_message(message(body))

    assert error.detail == %{field: "order_id"}
  end

  # ---

  defp message(body) do
    topic = Mq.Topic.new!("ingest.orders")
    {:ok, message} = Mq.Message.new(topic, %{}, body)
    message
  end
end
