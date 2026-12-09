defmodule ProjectIngest.Source.SupervisorTest do
  @moduledoc """
  Дерево источника: fake-читатель и подписчик подняты приложением, их метки совпадают со списками
  наблюдения, а выключенный компонент не занимает процессов.

  Дерево перечитывания Postgres DLQ идёт отдельным ребёнком того же компонента: у него свой
  `dlq_writer` и свой подписчик, а списки наблюдения и DLQ-читателей склеены.
  """

  use ExUnit.Case, async: false

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
  alias ProjectIngest.Source.Subscriber
  alias ProjectIngest.Source.Supervisor

  test "включённое дерево: fake-читатель, подписчик и watch_list" do
    assert [{SubscriberSupervisor, opts}, {SubscriberSupervisor, dlq_opts}] = Supervisor.children()
    assert opts[:enabled] == true
    assert opts[:name] == Supervisor
    assert dlq_opts[:name] == DlqSupervisor

    assert {Core.Mq.Dlq.Writer, dlq_writer} = opts[:dlq_writer]
    assert dlq_writer[:repo] == Project.Infra.DAO
    assert dlq_writer[:subscriber_name] == Subscriber.subscriber_name()
    assert dlq_writer[:name] == Supervisor.dlq_writer_name()

    assert [subscriber_opts] = Supervisor.subscribers()
    assert subscriber_opts[:name] == Subscriber
    assert subscriber_opts[:topic] == Subscriber.topic()

    assert Process.whereis(Supervisor.reader_name()) != nil
    assert Process.whereis(Subscriber) != nil

    topic = Subscriber.topic()
    watch = Supervisor.watch_list()

    assert %{component: "mq_reader:ingest:" <> ^topic, name: reader} =
             Enum.find(watch, &String.starts_with?(&1.component, "mq_reader:ingest:"))

    assert reader == Supervisor.reader_name()
    assert Enum.any?(watch, &(&1.component == "mq_subscriber:ingest:#{topic}" and &1.name == Subscriber))
    assert Enum.any?(watch, &(&1.component == "mq_dlq_writer:ingest" and &1.name == Supervisor.dlq_writer_name()))

    assert [%{component: "mq_reader:ingest-dlq:" <> ^topic, name: dlq_reader}] = Supervisor.dlq_readers()
    assert dlq_reader == DlqSupervisor.reader_name()
    assert Enum.member?(watch, %{component: "mq_reader:ingest-dlq:#{topic}", name: dlq_reader})
    assert Enum.member?(watch, %{component: "mq_subscriber:ingest-dlq:#{topic}", name: DlqSupervisor.subscriber_name()})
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
    dlq_previous = Application.get_env(:project_app, DlqSupervisor)

    Application.put_env(:project_app, Supervisor, Keyword.put(previous, :enabled, false))
    Application.put_env(:project_app, DlqSupervisor, Keyword.put(dlq_previous, :enabled, false))

    on_exit(fn ->
      Application.put_env(:project_app, Supervisor, previous)
      Application.put_env(:project_app, DlqSupervisor, dlq_previous)
    end)

    assert Supervisor.children() == []
    assert Supervisor.watch_list() == []
    assert Supervisor.dlq_readers() == []
  end
end
