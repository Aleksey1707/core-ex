defmodule Project.Authz do
  @moduledoc """
  Порт проверки доступа приложения.

  У профиля `app-crud` модели прав нет, поэтому реализация — заглушка `Project.Authz.Stub`;
  выбор и реестр пространств задаёт `config :project, Project.Authz`.
  """

  use Boundary,
    deps: [],
    exports: [Errors]

  @required ~w(account namespace)a
  @optional ~w(namespaces)a

  @typedoc "Тип учётной записи: атом или список типов общего чтения."
  @type account :: atom() | [atom()]

  @typedoc "Операция пространства разрешений."
  @type operation :: atom()

  @doc "Проверить операции пространства для учётной записи контекста."
  @callback check(account(), atom(), [operation()], Core.Context.t()) :: Core.Result.unit()

  @doc """
  Объявить пространство проверки на модуле usecases и импортировать `check_user/2,3`.

  Опции: `account:` — тип учётной записи (атом или список), `namespace:` — пространство модуля,
  `namespaces:` — дополнительные пространства для `check_user/3`.
  """
  @spec __using__(keyword()) :: Macro.t()

  defmacro __using__(opts) do
    :ok = validate_opts!(opts)
    account = Keyword.fetch!(opts, :account)
    namespace = Keyword.fetch!(opts, :namespace)
    namespaces = Keyword.get(opts, :namespaces, [])

    quote do
      @authz_account unquote(account)
      @authz_namespace unquote(namespace)
      @authz_namespaces unquote(Enum.uniq([namespace | namespaces]))
      import Project.Authz, only: [check_user: 2, check_user: 3]
    end
  end

  @doc "Проверить доступ к пространству модуля декларации."
  @spec check_user(Macro.t(), Macro.t()) :: Macro.t()

  defmacro check_user(ops, context) do
    quote do
      Project.Authz.check(@authz_account, @authz_namespace, unquote(ops), unquote(context))
    end
  end

  @doc "Проверить доступ к пространству из `namespaces:` декларации."
  @spec check_user(Macro.t(), Macro.t(), Macro.t()) :: Macro.t()

  defmacro check_user(namespace, ops, context) do
    quote do
      Project.Authz.check(@authz_account, unquote(namespace), unquote(ops), unquote(context))
    end
  end

  @doc "Проверить операции пространства реализацией, которую называет конфигурация."
  @spec check(account(), atom(), [operation()], Core.Context.t()) :: Core.Result.unit()

  def check(accounts, namespace, ops, %Core.Context{} = context) do
    impl().check(accounts, namespace, ops, context)
  end

  @doc "Реестр пространств разрешений: MFA корня из `namespaces:` конфигурации."
  @spec namespaces() :: [{atom(), {String.t(), [atom()]}}]

  def namespaces do
    {module, function, args} = config() |> Keyword.fetch!(:namespaces)
    apply(module, function, args)
  end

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
              "(config :project, Project.Authz, impl:)"
    end

    unless is_list(namespaces()) do
      raise ArgumentError,
            "Project.Authz: реестр пространств не список (config :project, Project.Authz, namespaces:)"
    end

    :ok
  end

  @doc false
  @spec impl() :: module()

  def impl, do: config() |> Keyword.fetch!(:impl)

  # ---

  defp config, do: Application.fetch_env!(:project, __MODULE__)

  defp validate_opts!(opts) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError, "Project.Authz: ожидается keyword-список опций, получено #{inspect(opts)}"
    end

    unknown = Keyword.keys(opts) -- (@required ++ @optional)

    if unknown != [] do
      raise ArgumentError, "Project.Authz: неизвестные опции #{inspect(unknown)}"
    end

    for key <- @required, not Keyword.has_key?(opts, key) do
      raise ArgumentError, "Project.Authz: отсутствует обязательная опция #{inspect(key)}"
    end

    :ok
  end
end
