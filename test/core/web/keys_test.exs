defmodule Core.Web.KeysTest do
  use ExUnit.Case,
    async: true

  alias Core.Web.Keys

  test "camelize рекурсивно переводит ключи в camelCase" do
    assert Keys.camelize(%{"aggregate_id" => 1, :created_at => "x"}) == %{
             "aggregateId" => 1,
             "createdAt" => "x"
           }

    assert Keys.camelize(%{"steps" => [%{"sent_at" => 1}]}) == %{
             "steps" => [%{"sentAt" => 1}]
           }
  end

  test "snakify рекурсивно переводит ключи в snake_case" do
    assert Keys.snakify(%{"aggregateId" => 1, :createdAt => "x"}) == %{
             "aggregate_id" => 1,
             "created_at" => "x"
           }

    assert Keys.snakify(%{"steps" => [%{"sentAt" => 1}]}) == %{
             "steps" => [%{"sent_at" => 1}]
           }
  end

  test "struct — значение, а не вложенная map" do
    at = ~U[2026-09-03 00:00:00Z]
    sum = Decimal.new("1.5")

    assert Keys.camelize(%{"created_at" => at, "total_sum" => sum}) == %{
             "createdAt" => at,
             "totalSum" => sum
           }

    assert Keys.snakify(%{"createdAt" => at}) == %{"created_at" => at}
  end

  test "скаляры и nil проходят как есть" do
    for value <- ["as_is", nil, 42, :atom] do
      assert Keys.camelize(value) == value
      assert Keys.snakify(value) == value
    end
  end

  test "snakify обратен camelize на snake_case-ключах" do
    source = %{
      "id" => 1,
      "aggregate_id" => 2,
      "created_at" => "x",
      "steps" => [%{"sent_at" => 1, "owner_id" => 2}]
    }

    camelized = Keys.camelize(source)

    assert Keys.snakify(camelized) == source
  end

  test "except исключает ключ и его поддерево из преобразования" do
    source = %{"aggregate_id" => 1, "raw_data" => %{"user_name" => 2}, :metadata => %{"a_b" => 3}}

    assert Keys.camelize(source, except: ["raw_data", :metadata]) == %{
             "aggregateId" => 1,
             "raw_data" => %{"user_name" => 2},
             "metadata" => %{"a_b" => 3}
           }

    assert Keys.snakify(%{"aggregateId" => 1, "rawData" => %{"userName" => 2}},
             except: ["rawData"]
           ) == %{"aggregate_id" => 1, "rawData" => %{"userName" => 2}}
  end

  test "опечатка в ключе опций → ArgumentError" do
    assert_raise ArgumentError, ~r/^Core.Web.Keys.camelize\/2: unknown options \[:excpt\]/, fn ->
      Keys.camelize(%{"raw_data" => 1}, excpt: ["raw_data"])
    end
  end

  test "преобразование одного ключа принимает atom и строку" do
    assert Keys.camelize_key(:aggregate_id) == "aggregateId"
    assert Keys.camelize_key("aggregate_id") == "aggregateId"
    assert Keys.camelize_key("id") == "id"

    assert Keys.snakify_key(:aggregateId) == "aggregate_id"
    assert Keys.snakify_key("aggregateId") == "aggregate_id"
    assert Keys.snakify_key("ID") == "i_d"
    assert Keys.snakify_key("already_snake") == "already_snake"
  end
end
