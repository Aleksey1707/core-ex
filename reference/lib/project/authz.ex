defmodule Project.Authz do
  @moduledoc """
  Порт проверки доступа приложения.

  У профиля `app-crud` модели прав нет, поэтому реализация — заглушка `Project.Authz.Stub`;
  выбор и реестр пространств задаёт `config :project, Project.Authz`.
  """

  use Boundary,
    deps: [],
    exports: [Errors]

  @required ~w(user_type ns)a
  @optional ~w(extra_ns)a

  @typedoc "Тип пользователя: атом или список типов общего чтения."
  @type user_type :: atom() | [atom()]

  @typedoc "Операция пространства разрешений."
  @type operation :: atom()

  @doc "Проверить операции пространства для типа пользователя контекста."
  @callback check(user_type(), atom(), [operation()], Core.Context.t()) :: Core.Result.unit()

  @doc """
  Объявить пространство проверки на модуле usecases и импортировать `check_access/2,3`.

  Опции: `user_type:` — тип пользователя (атом или список), `ns:` — пространство модуля,
  `extra_ns:` — дополнительные пространства для `check_access/3` (атом или список атомов).
  """
  @spec __using__(keyword()) :: Macro.t()

  defmacro __using__(opts) do
    :ok = validate_opts!(opts)
    user_type = Keyword.fetch!(opts, :user_type)
    ns = Keyword.fetch!(opts, :ns)
    extra_ns = opts |> Keyword.get(:extra_ns, []) |> List.wrap()

    quote do
      @authz_user_type unquote(user_type)
      @authz_module_ns unquote(ns)
      @authz_declared_ns unquote(Enum.uniq([ns | extra_ns]))
      import Project.Authz, only: [check_access: 2, check_access: 3]
    end
  end

  @doc "Проверить доступ к пространству модуля декларации; операции — атом или непустой список атомов."
  @spec check_access(Macro.t(), Macro.t()) :: Macro.t()

  defmacro check_access(ops, context) do
    :ok = non_empty_ops!(ops, __CALLER__)

    quote do
      Project.Authz.check(
        @authz_user_type,
        @authz_module_ns,
        List.wrap(unquote(ops)),
        unquote(context)
      )
    end
  end

  @doc "Проверить доступ к пространству из `extra_ns:`; операции — атом или непустой список атомов."
  @spec check_access(Macro.t(), Macro.t(), Macro.t()) :: Macro.t()

  defmacro check_access(ns, ops, context) do
    :ok = non_empty_ops!(ops, __CALLER__)

    quote do
      Project.Authz.check(@authz_user_type, unquote(ns), List.wrap(unquote(ops)), unquote(context))
    end
  end

  @doc "Проверить операции пространства реализацией; пустой список или `nil` — ошибка."
  @spec check(user_type(), atom(), [operation()], Core.Context.t()) :: Core.Result.unit()

  def check(user_types, ns, ops, %Core.Context{} = context) do
    :ok = check_ops!(ops)
    impl().check(user_types, ns, ops, context)
  end

  @doc "Реестр пространств разрешений: MFA корня из `ns:` конфигурации."
  @spec ns() :: [{atom(), {String.t(), [atom()]}}]

  def ns do
    {module, function, args} = config() |> Keyword.fetch!(:ns)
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

    unless is_list(ns()) do
      raise ArgumentError,
            "Project.Authz: реестр пространств не список (config :project, Project.Authz, ns:)"
    end

    :ok
  end

  @doc false
  @spec impl() :: module()

  def impl, do: config() |> Keyword.fetch!(:impl)

  # ---

  defp config, do: Application.fetch_env!(:project, __MODULE__)

  defp check_ops!([_ | _] = ops) do
    if Enum.all?(ops, &is_atom/1) and nil not in ops do
      :ok
    else
      raise ArgumentError, "Project.Authz: операции — атомы"
    end
  end

  defp check_ops!(_ops), do: raise(ArgumentError, "Project.Authz: операции не заданы")

  defp non_empty_ops!(ops, caller) when ops in [nil, []] do
    raise CompileError,
      file: caller.file,
      line: caller.line,
      description: "Project.Authz: операции не заданы"
  end

  defp non_empty_ops!(_ops, _caller), do: :ok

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
