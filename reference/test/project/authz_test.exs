defmodule Project.AuthzTest do
  @moduledoc """
  Публичный контракт порта `Project.Authz`: декларация usecases, `check_access/2,3`, реестр
  пространств и проверка конфигурации на старте.
  """

  use ExUnit.Case,
    async: true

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

  test "реестр пространств порта — `ProjectApp.authz_ns/0`" do
    assert Project.Authz.ns() == ProjectApp.authz_ns()
  end

  test "check_access/2 и check_access/3 идут через выбранную реализацию" do
    context = Project.ContextFactory.system()

    assert :ok = Orders.read(context)
    assert :ok = Orders.write(context)
  end

  test "validate!/0 принимает заглушку и реестр" do
    assert :ok = Project.Authz.validate!()
  end
end
