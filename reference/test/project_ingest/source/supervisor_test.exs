defmodule ProjectIngest.Source.SupervisorTest do
  @moduledoc """
  Дерево источника: fake-читатель и подписчик подняты приложением, их метки совпадают со списками
  наблюдения, а выключенный компонент не занимает процессов.

  Дерево перечитывания Postgres DLQ — отдельный корень со своим тумблером, `dlq_writer` и
  подписчиком; его списки наблюдения и DLQ-читателей склеивает корень приложения.
  """

  use ExUnit.Case,
    async: false

  alias Core.PubSub.MqSubscriberReliable.Supervisor, as: SubscriberSupervisor
  alias ProjectIngest.Dlq.Supervisor, as: DlqSupervisor
  alias ProjectIngest.Source.Subscriber
  alias ProjectIngest.Source.Supervisor

  test "включённое дерево: fake-читатель, подписчик и watch_list" do
    tree = Supervisor.tree_name()

    assert [{^tree, pid, :supervisor, [SubscriberSupervisor]}] =
             Elixir.Supervisor.which_children(Supervisor)

    assert is_pid(pid)

    opts = Supervisor.opts()
    assert opts[:enabled] == true
    assert opts[:name] == Supervisor.tree_name()
    assert opts[:component] == "ingest"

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

    assert Supervisor.dlq_readers() == []

    dlq_watch = DlqSupervisor.watch_list()

    assert [%{component: "mq_reader:ingest-dlq:" <> ^topic, name: dlq_reader}] = DlqSupervisor.dlq_readers()
    assert dlq_reader == DlqSupervisor.reader_name()
    assert Enum.member?(dlq_watch, %{component: "mq_reader:ingest-dlq:#{topic}", name: dlq_reader})

    assert Enum.member?(dlq_watch, %{
             component: "mq_subscriber:ingest-dlq:#{topic}",
             name: DlqSupervisor.subscriber_name()
           })
  end

  test "enabled: false не даёт процессов и элементов наблюдения" do
    disabled = Keyword.put(Supervisor.opts(), :enabled, false)

    assert SubscriberSupervisor.watch_list(disabled) == []
    assert SubscriberSupervisor.stream_readers(disabled) == []
    assert SubscriberSupervisor.kafka_readers(disabled) == []
    assert SubscriberSupervisor.dlq_readers(disabled) == []
  end

  test "выключенный компонент не входит в дерево приложения" do
    previous = Application.get_env(:project, Supervisor)
    dlq_previous = Application.get_env(:project, DlqSupervisor)

    Application.put_env(:project, Supervisor, Keyword.put(previous, :enabled, false))
    Application.put_env(:project, DlqSupervisor, Keyword.put(dlq_previous, :enabled, false))

    on_exit(fn ->
      Application.put_env(:project, Supervisor, previous)
      Application.put_env(:project, DlqSupervisor, dlq_previous)
    end)

    assert Supervisor.opts()[:enabled] == false
    assert Supervisor.start_link([]) == :ignore
    assert Supervisor.watch_list() == []
    assert Supervisor.dlq_readers() == []
  end
end
