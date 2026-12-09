defmodule Project.AuthzTest do
  @moduledoc """
  Публичный контракт порта `Project.Authz`: декларация usecases, `check_user/2,3`, реестр
  пространств и проверка конфигурации на старте.
  """

  use ExUnit.Case, async: true

  defmodule Orders do
    @moduledoc false

    use Project.Authz, account: :client, namespace: :orders, namespaces: [:order_files]

    @spec read(Core.Context.t()) :: Core.Result.unit()
    def read(context), do: check_user(~w(read)a, context)

    @spec write(Core.Context.t()) :: Core.Result.unit()
    def write(context), do: check_user(:order_files, ~w(create)a, context)
  end

  test "реестр пространств порта — `ProjectApp.authz_namespaces/0`" do
    assert Project.Authz.namespaces() == ProjectApp.authz_namespaces()
  end

  test "check_user/2 и check_user/3 идут через выбранную реализацию" do
    context = Project.ContextFactory.system()

    assert :ok = Orders.read(context)
    assert :ok = Orders.write(context)
  end

  test "validate!/0 принимает заглушку и реестр" do
    assert :ok = Project.Authz.validate!()
  end
end
