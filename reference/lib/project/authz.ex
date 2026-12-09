defmodule Project.Authz do
  @moduledoc """
  Порт проверки доступа приложения.

  У профиля `app-crud` модели прав нет, поэтому реализация — заглушка `Project.Authz.Stub`;
  выбор задаёт `config :project_app, Project.Authz`.
  """

  use Boundary,
    deps: [],
    exports: [Errors, Stub]

  @typedoc "Тип учётной записи: атом или список типов общего чтения."
  @type account :: atom() | [atom()]

  @typedoc "Операция пространства разрешений."
  @type operation :: atom()

  @doc "Проверить операции пространства для учётной записи контекста."
  @callback check(account(), atom(), [operation()], Core.Context.t()) :: Core.Result.unit()

  @doc """
  Проверить выбранную конфигурацией реализацию до подъёма дерева.

  Ключ читается в рантайме: литерал реализации в порте был бы ссылкой на контекст прав.
  """
  @spec validate!() :: :ok

  def validate! do
    impl = impl()

    unless Core.Helper.Module.exports?(impl, :check, 4) do
      raise ArgumentError,
            "Project.Authz: реализация #{inspect(impl)} не экспортирует check/4 " <>
              "(config :project_app, Project.Authz)"
    end

    :ok
  end

  @doc false
  @spec impl() :: module()

  def impl, do: Application.get_env(:project_app, __MODULE__, Project.Authz.Stub)
end
