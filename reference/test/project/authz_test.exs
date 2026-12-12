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
end
