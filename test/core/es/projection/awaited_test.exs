defmodule Core.Es.Projection.AwaitedTest do
  # Отметка дерева — глобальное состояние ноды, блокировка пачки и строка чекпоинта держатся до
  # конца sandbox-транзакции теста.
  use Core.DataCase,
    async: false

  import Core.EsAggregateRepoContract, only: [close: 0, open: 1, write!: 3]

  alias Core.Config
  alias Core.DAO.Transact
  alias Core.Es
  alias Core.EsFixture
  alias Core.EsFixture.Account
  alias Core.EventFixture
  alias Core.Telemetry
  alias Core.Version

  require Config

  @projection EsFixture.Projection
  @account_repo Config.repo!(Account.Repo)
  @mark_key Es.Projection.Supervisor.Mark

  setup do
    on_exit(fn -> :persistent_term.erase(@mark_key) end)
  end

  describe "awaited/3" do
    test ":none — :accepted без ожидания и без дерева проекций" do
      :persistent_term.erase(@mark_key)

      assert :accepted = @projection.awaited(Account, Account.ID.new(), :none)
    end

    test "проекция дождалась — :projected" do
      mark!([@projection], await: :inline)
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])

      assert :projected = @projection.awaited(Account, account, 1_000)
    end

    test "таймаут ожидания — :accepted" do
      mark!([@projection])
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      assert :ok = Es.Projection.Test.run_until_idle(@projection)
      write!(@account_repo, account, [close()])

      assert :accepted = @projection.awaited(Account, account, 50)
    end

    test "проекция в пересборке — :accepted" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      mark!([@projection])

      assert :accepted = @projection.awaited(Account, account, 30_000)
    end
  end

  describe "awaited/4" do
    test ":none — :accepted без ожидания и без дерева проекций" do
      :persistent_term.erase(@mark_key)

      assert :accepted =
               @projection.awaited(Account, Account.ID.new(), Version.new!(1), :none)
    end

    test "событие версии обработано — :projected" do
      mark!([@projection], await: :inline)
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])

      assert :projected = @projection.awaited(Account, account, Version.new!(1), 1_000)
    end

    test "события версии нет за таймаут — :accepted" do
      mark!([@projection], await: :inline)
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])

      assert :accepted = @projection.awaited(Account, account, Version.new!(2), 100)
    end

    test "проекция в пересборке — :accepted" do
      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])
      mark!([@projection])

      assert :accepted = @projection.awaited(Account, account, Version.new!(2), 30_000)
    end
  end

  describe "исход ожидания" do
    test "у :none telemetry нет, у ожидания — одно событие await" do
      test = self()
      handler = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          handler,
          Telemetry.event([:es, :projection, :await]),
          fn _event, measurements, metadata, pid ->
            send(pid, {:await, metadata, measurements})
          end,
          test
        )

      on_exit(fn -> :telemetry.detach(handler) end)
      mark!([@projection], await: :inline)

      assert :accepted = @projection.awaited(Account, Account.ID.new(), :none)
      refute_received {:await, _, _}

      account = Account.ID.new()
      write!(@account_repo, account, [open("Счёт")])

      assert :projected = @projection.awaited(Account, account, 1_000)
      assert_receive {:await, %{projection: "es_fixture", result: :ok}, _measurements}
      refute_received {:await, _, _}

      write!(@account_repo, account, [close()])

      assert :projected = @projection.awaited(Account, account, Version.new!(2), 1_000)
      assert_receive {:await, %{projection: "es_fixture", result: :ok}, _measurements}
      refute_received {:await, _, _}
    end
  end

  describe "ошибки программиста" do
    test "чужой агрегат и ID другого агрегата — FunctionClauseError" do
      # Модуль через Module.concat: литерал чужого агрегата дал бы предупреждение типов на этом
      # вызове, а тест проверяет рантайм-клаузу.
      aggregate = Module.concat([EventFixture])
      id = Account.ID.new()

      assert_raise FunctionClauseError, fn ->
        @projection.awaited(aggregate, id, 100)
      end

      assert_raise FunctionClauseError, fn ->
        @projection.awaited(aggregate, id, Version.new!(1), 100)
      end

      aggregate = Module.concat([Account])
      id = EventFixture.AggID.new()

      assert_raise FunctionClauseError, fn ->
        @projection.awaited(aggregate, id, 100)
      end

      assert_raise FunctionClauseError, fn ->
        @projection.awaited(aggregate, id, Version.new!(1), 100)
      end
    end

    test "вызов внутри транзакции — ArgumentError ожидания" do
      mark!([@projection])

      assert_raise ArgumentError, ~r/вызвана внутри транзакции/, fn ->
        Transact.run(TestRepo, fn ->
          @projection.awaited(Account, Account.ID.new(), 100)
        end)
      end
    end
  end

  defp mark!(projections, opts \\ []) do
    :ignore =
      Es.Projection.Supervisor.start_link([projections: projections, enabled: false] ++ opts)

    :ok
  end
end
