defmodule Core.DAO.SavepointTest do
  use Core.DataCase,
    async: true

  alias Core.DAO.Savepoint
  alias Core.EsFixture.Projection.Row

  defmodule OutsideDao do
    @moduledoc false

    def in_transaction?, do: false
  end

  defmodule Subject do
    @moduledoc false

    use Core.DAO.Savepoint

    @savepoint []
    def insert(name) do
      {1, nil} = Core.TestRepo.insert_all(Row, [row(name)])
      {:ok, Core.TestRepo.in_transaction?()}
    end

    @savepoint []
    def insert_and_fail(name) do
      {1, nil} = Core.TestRepo.insert_all(Row, [row(name)])
      {:error, :rejected}
    end

    @savepoint []
    def insert_and_raise(name) do
      {1, nil} = Core.TestRepo.insert_all(Row, [row(name)])
      raise "boom"
    end

    @savepoint dao: Core.DAO.SavepointTest.OutsideDao
    def on_outside_dao(value), do: {:ok, value}

    @savepoint []
    defp private(name) do
      {1, nil} = Core.TestRepo.insert_all(Row, [row(name)])
      {:error, :private_rejected}
    end

    def call_private(name), do: private(name)

    @savepoint []
    def multiple(:first, value), do: {:ok, {:first, value}}

    def multiple(:second, value) do
      {1, nil} = Core.TestRepo.insert_all(Row, [row(value)])
      {:error, :second_rejected}
    end

    defp row(name) do
      %{
        aggregate_type: "savepoint",
        aggregate_id: Ecto.UUID.generate(),
        name: name,
        closed: false
      }
    end
  end

  test "вне транзакции — ArgumentError до SAVEPOINT" do
    assert_raise ArgumentError, ~r/^DAO\.Savepoint: run вызван вне транзакции/, fn ->
      Savepoint.run(TestRepo, fn -> :ok end)
    end
  end

  test "успех — RELEASE, внешняя TX жива" do
    assert {:ok, :ok} =
             TestRepo.transact(fn ->
               assert :ok = Savepoint.run(TestRepo, fn -> :ok end)
               assert {:ok, %{rows: [[1]]}} = Ecto.Adapters.SQL.query(TestRepo, "SELECT 1", [])
               {:ok, :ok}
             end)
  end

  test "{:error, _} — откат savepoint, возвращает ошибку" do
    assert {:ok, {:error, :boom}} =
             TestRepo.transact(fn ->
               assert {:error, :boom} = Savepoint.run(TestRepo, fn -> {:error, :boom} end)
               assert {:ok, %{rows: [[1]]}} = Ecto.Adapters.SQL.query(TestRepo, "SELECT 1", [])
               {:ok, {:error, :boom}}
             end)
  end

  test "исключение — откат savepoint и пробрасывает исходное" do
    assert {:ok, :reraised} =
             TestRepo.transact(fn ->
               assert_raise RuntimeError, "boom", fn ->
                 Savepoint.run(TestRepo, fn -> raise "boom" end)
               end

               assert {:ok, %{rows: [[1]]}} = Ecto.Adapters.SQL.query(TestRepo, "SELECT 1", [])
               {:ok, :reraised}
             end)
  end

  describe "аннотация" do
    test "тело исполняется в savepoint, внешняя TX жива" do
      assert {:ok, true} = TestRepo.transact(fn -> Subject.insert("аннотация") end)

      assert names() == ["аннотация"]
    end

    test "{:error, _} откатывает шаг, внешняя TX жива" do
      assert {:ok, :checked} =
               TestRepo.transact(fn ->
                 assert {:error, :rejected} = Subject.insert_and_fail("откат")
                 assert {:ok, %{rows: [[1]]}} = Ecto.Adapters.SQL.query(TestRepo, "SELECT 1", [])
                 {:ok, :checked}
               end)

      assert names() == []
    end

    test "исключение откатывает шаг и уходит вызывающему" do
      assert {:ok, :checked} =
               TestRepo.transact(fn ->
                 assert_raise RuntimeError, "boom", fn -> Subject.insert_and_raise("исключение") end

                 {:ok, :checked}
               end)

      assert names() == []
    end

    test "dao: — репозиторий проверки транзакции" do
      assert {:ok, :inside} =
               TestRepo.transact(fn ->
                 assert_raise ArgumentError, ~r/вне транзакции/, fn ->
                   Subject.on_outside_dao(:value)
                 end

                 {:ok, :inside}
               end)
    end

    test "defp аннотируется" do
      assert {:ok, :checked} =
               TestRepo.transact(fn ->
                 assert {:error, :private_rejected} = Subject.call_private("defp")
                 assert {:ok, %{rows: [[1]]}} = Ecto.Adapters.SQL.query(TestRepo, "SELECT 1", [])
                 {:ok, :checked}
               end)

      assert names() == []
    end

    test "несколько клауз — обёрнута каждая" do
      assert {:ok, {:first, 1}} = TestRepo.transact(fn -> Subject.multiple(:first, 1) end)

      assert {:ok, :checked} =
               TestRepo.transact(fn ->
                 assert {:error, :second_rejected} = Subject.multiple(:second, "вторая клауза")
                 {:ok, :checked}
               end)

      assert names() == []
    end
  end

  describe "ошибки сборки" do
    test "форма значения" do
      for value <- ["nil", "123", ~s|"dao"|, "{:dao, 1}"] do
        assert_compile_error(~r/^DAO\.Savepoint: f\/1: @savepoint: ожидается keyword-список опций/, """
        @savepoint #{value}
        def f(value), do: value
        """)
      end
    end

    test "неизвестный ключ" do
      assert_compile_error(~r/^DAO\.Savepoint: f\/1: @savepoint: unknown options \[:save\]/, """
      @savepoint save: 1
      def f(value), do: value
      """)
    end

    test "dao: не атом" do
      assert_compile_error(~r/^DAO\.Savepoint: f\/1: @savepoint: invalid value for :dao option/, """
      @savepoint dao: "Core.TestRepo"
      def f(value), do: value
      """)
    end

    test "dao: nil" do
      assert_compile_error(~r/^DAO\.Savepoint: f\/1: @savepoint: dao: — модуль, получено nil$/, """
      @savepoint dao: nil
      def f(value), do: value
      """)
    end

    test "повтор ключа" do
      assert_compile_error(~r/^DAO\.Savepoint: f\/1: @savepoint: повтор ключей: \[:dao\]$/, """
      @savepoint dao: Core.TestRepo, dao: Core.TestRepo
      def f(value), do: value
      """)
    end

    test "опции у use" do
      module = "Core.DAO.SavepointTest.CompiledUse#{System.unique_integer([:positive])}"

      assert_raise CompileError, ~r/^DAO\.Savepoint: неизвестные опции: \[:dao\]$/, fn ->
        Code.compile_string("""
        defmodule #{module} do
          use Core.DAO.Savepoint, dao: Core.TestRepo
        end
        """)
      end
    end

    test "над defmacro" do
      assert_compile_error(
        ~r/^DAO\.Savepoint: m\/1: @savepoint стоит над defmacro: аннотация — только у def, defp$/,
        """
        @savepoint []
        defmacro m(value), do: value
        """
      )
    end
  end

  defp names, do: TestRepo.all(from(r in Row, select: r.name))

  defp assert_compile_error(message, body) do
    assert_raise CompileError, message, fn -> compile(body) end
  end

  defp compile(body) do
    module = "Core.DAO.SavepointTest.Compiled#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{module} do
      @moduledoc false
      use Core.DAO.Savepoint

    #{body}
    end
    """)
  end
end
