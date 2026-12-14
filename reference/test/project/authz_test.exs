defmodule Project.AuthzTest do
  @moduledoc """
  Публичный контракт порта `Project.Authz`: декларация usecases, `check_access/2,3`, реестр
  пространств и проверка конфигурации на старте.
  """

  use ExUnit.Case,
    async: false

  defmodule Catalog do
    @moduledoc false

    @behaviour Project.Authz

    @impl true
    def check(_user_types, ns, ops, %Core.Context{}) do
      send(self(), {:authz, ns, ops})
      :ok
    end
  end

  defmodule Orders do
    @moduledoc false

    use Project.Authz,
      user_type: :client,
      ns: :orders,
      extra_ns: [:order_files]

    @spec read(Core.Context.t()) :: Core.Result.unit()
    def read(context), do: check_access(~w(read)a, context)

    @spec write(Core.Context.t()) :: Core.Result.unit()
    def write(context), do: check_access(:order_files, ~w(create)a, context)
  end

  defmodule OrdersAtom do
    @moduledoc false

    use Project.Authz,
      user_type: :client,
      ns: :orders,
      extra_ns: :order_files

    @spec read(Core.Context.t()) :: Core.Result.unit()
    def read(context), do: check_access(:read, context)

    @spec write(Core.Context.t()) :: Core.Result.unit()
    def write(context), do: check_access(:order_files, :create, context)
  end

  test "реестр пространств порта — `ProjectApp.authz_ns/0`" do
    assert Project.Authz.ns() == ProjectApp.authz_ns()
  end

  test "check_access/2 и check_access/3 идут через выбранную реализацию" do
    context = Project.ContextFactory.system()

    assert :ok = Orders.read(context)
    assert :ok = Orders.write(context)
    assert :ok = OrdersAtom.read(context)
    assert :ok = OrdersAtom.write(context)
  end

  test "атом и список нормализуются в список до реализации" do
    previous = Application.fetch_env!(:project, Project.Authz)

    Application.put_env(
      :project,
      Project.Authz,
      Keyword.put(previous, :impl, __MODULE__.Catalog)
    )

    on_exit(fn -> Application.put_env(:project, Project.Authz, previous) end)

    context = Project.ContextFactory.system()

    assert :ok = OrdersAtom.read(context)
    assert_received {:authz, :orders, [:read]}

    assert :ok = OrdersAtom.write(context)
    assert_received {:authz, :order_files, [:create]}

    assert :ok = Orders.read(context)
    assert_received {:authz, :orders, [:read]}

    assert :ok = Orders.write(context)
    assert_received {:authz, :order_files, [:create]}
  end

  test "пустой список и nil в операциях — CompileError" do
    for ops <- ["[]", "nil"] do
      module = "Project.AuthzTest.Empty#{System.unique_integer([:positive])}"

      assert_raise CompileError, fn ->
        Code.compile_string("""
        defmodule #{module} do
          use Project.Authz,
            user_type: :client,
            ns: :orders

          def read(context), do: check_access(#{ops}, context)
        end
        """)
      end
    end
  end

  test "validate!/0 принимает заглушку и реестр" do
    assert :ok = Project.Authz.validate!()
  end

  test "опции use: extra_ns атом и список дают объявленные пространства" do
    atom = compile("user_type: :client, ns: :orders, extra_ns: :order_files")
    list = compile("user_type: ~w(client admin)a, ns: :orders, extra_ns: [:order_files, :orders]")

    assert atom.declared() == {:client, :orders, [:orders, :order_files]}
    assert list.declared() == {[:client, :admin], :orders, [:orders, :order_files]}
  end

  test "неизвестный ключ — CompileError" do
    assert_raise CompileError, ~r/Project.Authz: неизвестные опции: \[:extra\]/, fn ->
      compile("user_type: :client, ns: :orders, extra: []")
    end
  end

  test "отсутствующая обязательная опция — CompileError" do
    assert_raise CompileError, ~r/Project.Authz: нет обязательных опций: \[:ns\]/, fn ->
      compile("user_type: :client")
    end
  end

  test "не keyword-список — CompileError" do
    assert_raise CompileError, ~r/Project.Authz: ожидается литеральный keyword, получено :client/, fn ->
      compile(":client")
    end
  end

  test "пустой список user_type — допустимый тип" do
    module = compile("user_type: [], ns: :orders")

    assert module.declared() == {[], :orders, [:orders]}
  end

  test "extra_ns: nil нормализуется в пустой список" do
    module = compile("user_type: :client, ns: :orders, extra_ns: nil")

    assert module.declared() == {:client, :orders, [:orders]}
  end

  test "неверный тип user_type — CompileError" do
    for user_type <- ["\"client\"", "[:client, \"admin\"]"] do
      message = ~r/Project.Authz: user_type: ожидается атом или список атомов/

      assert_raise CompileError, message, fn ->
        compile("user_type: #{user_type}, ns: :orders")
      end
    end
  end

  test "неверный тип ns — CompileError" do
    assert_raise CompileError, ~r/Project.Authz: ns: ожидается атом, получено "orders"/, fn ->
      compile("user_type: :client, ns: \"orders\"")
    end
  end

  test "неверный тип extra_ns — CompileError" do
    for extra_ns <- ["1", "[:orders, \"files\"]"] do
      message = ~r/Project.Authz: extra_ns: ожидается атом или список атомов/

      assert_raise CompileError, message, fn ->
        compile("user_type: :client, ns: :orders, extra_ns: #{extra_ns}")
      end
    end
  end

  test "опция-выражение вместо литерала — CompileError" do
    assert_raise CompileError, ~r/Project.Authz: ns: ожидается литерал/, fn ->
      compile("user_type: :client, ns: String.to_atom(\"orders\")")
    end
  end

  # ---

  defp compile(opts) do
    module = Module.concat(__MODULE__, :"Opt#{System.unique_integer([:positive])}")

    Code.compile_string("""
    defmodule #{inspect(module)} do
      use Project.Authz, #{opts}

      def declared, do: {@authz_user_type, @authz_module_ns, @authz_declared_ns}
    end
    """)

    module
  end
end
