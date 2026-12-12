defmodule Core.Helper.OptionalClientTest do
  use ExUnit.Case,
    async: true

  alias Core.Helper.OptionalClient

  @opts [
    label: "Core.Mq.Test",
    client: RabbitMQStream.Connection,
    adapter: Core.Mq.Stream.Connection,
    dep: :rabbitmq_stream,
    requirement: "~> 0.4"
  ]

  test "клиент и адаптер на месте — :ok" do
    assert :ok = OptionalClient.ensure_available!(@opts)
  end

  test "клиента нет в сборке — про deps приложения" do
    opts = Keyword.put(@opts, :client, NoSuchBrokerClient)

    assert_raise ArgumentError, ~r/клиент :rabbitmq_stream не найден — добавьте/, fn ->
      OptionalClient.ensure_available!(opts)
    end
  end

  test "клиент есть, адаптера нет — про пересборку библиотеки" do
    opts = Keyword.put(@opts, :adapter, NoSuchBrokerAdapter)

    assert_raise ArgumentError, ~r/собрана без него — пересоберите/, fn ->
      OptionalClient.ensure_available!(opts)
    end
  end

  test "опечатка в собственных опциях названа по имени" do
    assert_raise ArgumentError,
                 ~r/^Core.Helper.OptionalClient.ensure_available!\/1: required :dep option not found/,
                 fn ->
                   OptionalClient.ensure_available!(Keyword.delete(@opts, :dep))
                 end

    assert_raise ArgumentError,
                 ~r/^Core.Helper.OptionalClient.ensure_available!\/1: unknown options \[:requirment\]/,
                 fn ->
                   OptionalClient.ensure_available!(Keyword.put(@opts, :requirment, "~> 0.4"))
                 end
  end
end
