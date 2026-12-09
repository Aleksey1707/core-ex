defmodule ProjectIngest.Source.SupervisorTest do
  @moduledoc """
  Дерево источника: fake-читатель и подписчик подняты приложением, их метки совпадают со списками
  наблюдения, а выключенный компонент не занимает процессов.
  """

  use ExUnit.Case, async: false

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Source.Subscriber
  alias ProjectIngest.Source.Supervisor

  test "включённое дерево: fake-читатель, подписчик и watch_list" do
    assert [{SubscriberSupervisor, opts}] = Supervisor.children()
    assert opts[:enabled] == true
    assert opts[:name] == Supervisor

    assert [subscriber_opts] = Supervisor.subscribers()
    assert subscriber_opts[:name] == Subscriber
    assert subscriber_opts[:topic] == Subscriber.topic()

    assert Process.whereis(Supervisor.reader_name()) != nil
    assert Process.whereis(Subscriber) != nil

    topic = Subscriber.topic()
    watch = Supervisor.watch_list()

    assert %{component: "mq_reader:ingest:" <> ^topic, name: reader} =
             Enum.find(watch, &String.starts_with?(&1.component, "mq_reader:"))

    assert reader == Supervisor.reader_name()
    assert Enum.any?(watch, &(&1.component == "mq_subscriber:ingest:#{topic}" and &1.name == Subscriber))
    assert Supervisor.dlq_readers() == []
  end

  test "enabled: false не даёт детей и элементов наблюдения" do
    disabled = Keyword.put(Supervisor.opts(), :enabled, false)

    assert SubscriberSupervisor.watch_list(disabled) == []
    assert SubscriberSupervisor.stream_readers(disabled) == []
    assert SubscriberSupervisor.kafka_readers(disabled) == []
    assert SubscriberSupervisor.dlq_readers(disabled) == []
  end

  test "выключенный компонент не входит в дерево приложения" do
    previous = Application.get_env(:project_app, Supervisor)
    disabled = Keyword.put(previous, :enabled, false)

    Application.put_env(:project_app, Supervisor, disabled)
    on_exit(fn -> Application.put_env(:project_app, Supervisor, previous) end)

    assert Supervisor.children() == []
    assert Supervisor.watch_list() == []
  end
end
