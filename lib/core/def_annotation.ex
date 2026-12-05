defmodule Core.DefAnnotation do
  @moduledoc """
  Публичный движок аннотаций над `def` (ADR-0102): владелец аннотации объявляет атрибут через
  `install/3`, получает `c:declare/1` один раз на функцию и `c:wrap/3` на каждую клаузу.

  ## Владелец

  Владелец — модуль с `declare/1` и `wrap/3`; его `__using__` возвращает результат `install/3`:

  ```text
  defmodule MyApp.Authorize do
    def declare(ctx), do: {:ok, permission(ctx.value)}
    def wrap(ctx, state, body), do: {:ok, quote(do: MyApp.Authorize.run(state, unquote(body)))}

    defmacro __using__(opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, opts)
    end
  end
  ```

  `use` владельца исключает `Kernel.def/1,2` из импорта и импортирует `def/1,2` движка.
  Атрибут владельца ставится над `def`: `declare/1` вызывается один раз на функцию (имя и
  арность), `wrap/3` — на каждую клаузу с её state. Значение атрибута — любой терм, включая
  `nil`; отсутствие атрибута — отдельное состояние, и `nil` аннотацию не снимает. `declare/1`
  видит `@doc` функции, а голова без тела с умолчаниями объявляет аннотацию на полной арности.
  Порядок вложенности обёрток — порядок `use`: первый `use` — внешний слой. Голова, паттерны,
  guards и домен функции остаются авторскими.

  `{:error, reason}` владельца поднимается как `CompileError`
  `<label>: <name>/<arity>: <reason>`; исключение в reason рендерится `Exception.message/1`.
  Владелец, не экспортирующий `declare/1` или `wrap/3`, отклоняется при `use`.

  ## Механика

  `def/2` оставляет голову как есть, а тело уходит в маркер, который раскрывается при сохранении
  определения, когда атрибут над функцией уже вычислен. Неявный `try` клаузы (`rescue`, `catch`,
  `after`, `else`) нормализуется до `wrap`: `do:` извлекается, остальное уходит в `try` внутри
  обёртки. `def/1` со статической головой объявляет аннотацию до `Kernel.def`. Динамическая
  голова с телом поддержана через функцию маркера; динамическая голова без тела не
  поддерживается.

  `def` из `quote` модуля с движком, раскрытый в модуле без `install`, — обычный `Kernel.def`.

  Всё происходит на этапе компиляции: движок принимает и возвращает AST, рантайм-эффектов нет.
  Модуль занимает в вызывающем атрибуты `@core_def_annotations` и
  `@core_def_annotation_state`.
  """

  alias Core.DefAnnotation.Context
  alias Core.Helper

  @label "DefAnnotation"
  @annotations :core_def_annotations
  @state :core_def_annotation_state
  @unset :"$core_def_annotation_unset"
  @required_keys ~w(attribute label)a
  @optional_keys ~w(options)a

  @doc """
  Объявить функцию и собрать состояние по значению атрибута.

  Вызывается движком один раз на функцию (`{name, arity}`) до сохранения её первой клаузы;
  `@doc` функции ещё виден. Успех — `{:ok, state}`, state получает `wrap/3` каждой клаузы.
  Отказ — `{:error, reason}`, движок поднимает `CompileError`
  `<label>: <name>/<arity>: <reason>`.
  """
  @callback declare(Context.t()) :: Core.Result.t(term(), reason())

  @doc """
  Обернуть тело клаузы.

  Вызывается на каждую клаузу после `declare/1`; `state` — то, что вернул `declare/1`
  для этой функции. Успех — `{:ok, body_ast}`; не-AST результат и `{:error, reason}` —
  `CompileError` в формате движка.
  """
  @callback wrap(Context.t(), term(), Macro.t()) :: Core.Result.t(Macro.t(), reason())

  @typedoc "Причина отказа владельца: текст или исключение."
  @type reason :: String.t() | Exception.t()

  # ===== подключение =====

  @doc """
  Подключить аннотацию владельца `owner` к `def` модуля.

  Вызывается из `__using__` владельца с его `__CALLER__` и `__MODULE__`. Опции:

  - `attribute:` — атом, обязателен: атрибут владельца над `def`;
  - `label:` — строка, обязательна: метка `CompileError` владельца и `install`;
  - `options:` — литеральный keyword, по умолчанию `[]`; приходит в
    `c:declare/1` и `c:wrap/3` как `Context.options`.

  Опции разбираются `Core.Helper.Opts` при раскрытии `use`. Модуль владельца обязан быть
  собран и экспортировать `declare/1` и `wrap/3`. Возвращает AST: импорт подменного `def` и
  регистрацию владельца в модуле.
  """
  @spec install(Macro.Env.t(), module(), keyword()) :: Macro.t()

  def install(%Macro.Env{} = env, owner, opts) when is_atom(owner) do
    opts = Helper.Opts.expand!(opts, env, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, [], @label)

    attribute = Helper.Opts.atom!(opts, :attribute, @label)
    label = Helper.Opts.binary!(opts, :label, @label)
    options = options!(opts)

    ensure_owner!(owner)

    quote do
      import Kernel, except: [def: 1, def: 2]
      import Core.DefAnnotation, only: [def: 1, def: 2]

      Core.DefAnnotation.__install__(
        __MODULE__,
        unquote(owner),
        {unquote(attribute), unquote(label), unquote(Macro.escape(options))}
      )
    end
  end

  @doc false
  @spec __install__(module(), module(), {atom(), String.t(), keyword()}) :: :ok

  def __install__(module, owner, {attribute, label, options}) do
    entries = owners(module)

    if Enum.any?(entries, fn {used_owner, _attribute, _label, _options} -> used_owner == owner end),
      do: Helper.Opts.reject!("#{label}: #{inspect(owner)}", "повторный use владельца аннотации")

    case Enum.find(entries, fn {_owner, used_attribute, _label, _options} -> used_attribute == attribute end) do
      nil ->
        :ok

      {used_owner, _attribute, _label, _options} ->
        Helper.Opts.reject!("#{label}: @#{attribute}", "атрибут уже занят владельцем #{inspect(used_owner)}")
    end

    if entries == [] do
      Module.register_attribute(module, @annotations, accumulate: true)
      Module.put_attribute(module, :on_definition, __MODULE__)
      Module.put_attribute(module, :before_compile, __MODULE__)
    end

    Module.register_attribute(module, attribute, [])
    Module.put_attribute(module, attribute, @unset)
    Module.put_attribute(module, @annotations, {owner, attribute, label, options})
    :ok
  end

  # ---

  defp ensure_owner!(owner) do
    case Code.ensure_compiled(owner) do
      {:module, _module} ->
        :ok

      {:error, reason} ->
        Helper.Opts.reject!("#{@label}: #{inspect(owner)}", "модуль владельца недоступен (#{reason})")
    end

    for {fun, arity} <- [declare: 1, wrap: 3] do
      unless Helper.Module.exports?(owner, fun, arity),
        do: Helper.Opts.reject!(@label, "модуль #{inspect(owner)} должен экспортировать #{fun}/#{arity}")
    end
  end

  defp options!(opts) do
    options = Keyword.get(opts, :options, [])

    if is_list(options) and Keyword.keyword?(options),
      do: options,
      else: Helper.Opts.reject!("#{@label}: options", "ожидается литеральный keyword, получено #{inspect(options)}")
  end

  # ===== def =====

  @doc """
  Подмена `Kernel.def/1` в модуле с аннотациями.

  Голова без тела в модуле с движком объявляет аннотацию и уходит в `Kernel.def/1`. Голова
  остаётся авторской; в модуле без движка — `Kernel.def/1` как есть.
  """
  # Credo читает `defmacro def(…)` как `def` без `@spec`, а `@spec def(…)` разобрать не может.
  # credo:disable-for-next-line Credo.Check.Readability.Specs
  defmacro def(call) do
    env = __CALLER__

    if engine?(env) do
      quote do
        Core.DefAnnotation.__head__(
          unquote(Macro.escape(env)),
          unquote(Macro.escape(call))
        )

        Kernel.def(unquote(call))
      end
    else
      quote(do: Kernel.def(unquote(call)))
    end
  end

  @doc """
  Подмена `Kernel.def/2`: тело клаузы раскрывается движком вместе с аннотациями над функцией.

  Голова не меняется: паттерны, guards, домен и кадр стека — авторские. Неявный `try` клаузы
  остаётся внутри обёртки. В модуле без движка — `Kernel.def/2` как есть; в модуле с движком тело
  без `do:` — тоже `Kernel.def/2` как есть, если над головой нет аннотации, иначе `CompileError`
  «раскрыт мимо движка».
  """
  # credo:disable-for-next-line Credo.Check.Readability.Specs
  defmacro def(call, expr) do
    env = __CALLER__

    cond do
      not engine?(env) ->
        quote(do: Kernel.def(unquote(call), unquote(expr)))

      Keyword.keyword?(expr) and Keyword.has_key?(expr, :do) ->
        quote do
          Kernel.def(
            unquote(call),
            do: Core.DefAnnotation.__body__(unquote(call), unquote(clause_body(expr)))
          )
        end

      true ->
        quote do
          Core.DefAnnotation.__misplaced_def__(unquote(env.module), unquote(Macro.escape(call)))
          Kernel.def(unquote(call), unquote(expr))
        end
    end
  end

  # ---

  defp engine?(%Macro.Env{} = env), do: {:macro, __MODULE__} in Macro.Env.lookup_import(env, {:def, 2})

  defp clause_body(expr) do
    {body, rest} = Keyword.pop(expr, :do)

    case rest do
      [] -> body
      rest -> {:try, [], [[{:do, body} | rest]]}
    end
  end

  # ===== раскрытие =====

  @doc false
  @spec __head__(Macro.Env.t(), Macro.t()) :: :ok

  def __head__(%Macro.Env{module: module} = env, call) do
    case static_fun(call) do
      nil ->
        if pending(module) != nil,
          do: reject_dynamic_head!(module)

        :ok

      {_name, _arity} = fun ->
        states = annotate_head(module, env, call, fun)
        Module.put_attribute(module, @state, states)
        :ok
    end
  end

  @doc false
  @spec __misplaced_def__(module(), Macro.t()) :: :ok

  def __misplaced_def__(module, call) do
    if pending(module) != nil,
      do: reject_misplaced_def!(module, call)

    :ok
  end

  @doc false
  @spec __body__(Macro.t(), Macro.t()) :: Macro.t()

  defmacro __body__(call, body) do
    %Macro.Env{module: module, function: {_name, _arity} = fun} = env = __CALLER__
    {body, states} = annotate_body(module, env, call, fun, body)
    Module.put_attribute(module, @state, states)
    body
  end

  # ---

  defp states(module), do: Module.get_attribute(module, @state) || %{}

  defp annotate_head(module, env, call, {_name, _arity} = fun) do
    Enum.reduce(owners(module), states(module), fn {owner, attribute, label, options}, states ->
      case attribute_value(module, attribute) do
        :none ->
          states

        {:ok, value} ->
          check_placement!(module, fun, attribute, label)
          Module.delete_attribute(module, attribute)
          ctx = context(env, call, value, fun, options)
          Map.put(states, {owner, fun}, {value, declare!(owner, ctx, label)})
      end
    end)
  end

  defp annotate_body(module, env, call, {_name, _arity} = fun, body) do
    {wrappers, states} =
      Enum.reduce(owners(module), {[], states(module)}, fn entry, acc ->
        annotate_clause(module, env, call, fun, entry, acc)
      end)

    wrapped =
      Enum.reduce(wrappers, body, fn {owner, ctx, state, label}, acc -> wrap!(owner, ctx, state, acc, label) end)

    {wrapped, states}
  end

  defp annotate_clause(module, env, call, fun, {owner, attribute, label, options}, {wrappers, states}) do
    key = {owner, fun}

    case attribute_value(module, attribute) do
      {:ok, value} ->
        check_placement!(module, fun, attribute, label)
        Module.delete_attribute(module, attribute)
        ctx = context(env, call, value, fun, options)
        declared = declare!(owner, ctx, label)
        {[{owner, ctx, declared, label} | wrappers], Map.put(states, key, {value, declared})}

      :none ->
        if Map.has_key?(states, key) do
          {value, state} = Map.fetch!(states, key)
          ctx = context(env, call, value, fun, options)
          {[{owner, ctx, state, label} | wrappers], states}
        else
          {wrappers, states}
        end
    end
  end

  defp check_placement!(module, fun, attribute, label) do
    where = where(label, fun)

    case Module.get_definition(module, fun) do
      nil -> :ok
      {:v1, _kind, _meta, []} -> Helper.Opts.reject!(where, "@#{attribute} ставится перед головой функции")
      {:v1, _kind, _meta, _clauses} -> Helper.Opts.reject!(where, "@#{attribute} ставится перед первой клаузой функции")
    end
  end

  defp declare!(owner, %Context{} = ctx, label) do
    where = where(label, ctx.function)

    case owner.declare(ctx) do
      {:ok, state} -> state
      {:error, reason} -> Helper.Opts.reject!(where, reason_text(reason))
      other -> Helper.Opts.reject!(where, "declare/1 вернул не Core.Result: #{inspect(other)}")
    end
  end

  defp wrap!(owner, %Context{} = ctx, state, body, label) do
    where = where(label, ctx.function)

    case owner.wrap(ctx, state, body) do
      {:ok, ast} ->
        case Macro.validate(ast) do
          :ok -> ast
          {:error, _reason} -> Helper.Opts.reject!(where, "wrap/3 вернул не-AST: #{inspect(ast)}")
        end

      {:error, reason} ->
        Helper.Opts.reject!(where, reason_text(reason))

      other ->
        Helper.Opts.reject!(where, "wrap/3 вернул не Core.Result: #{inspect(other)}")
    end
  end

  defp context(env, call, value, fun, options),
    do: %Context{
      env: env,
      call: call,
      value: value,
      function: fun,
      options: options
    }

  defp where(label, {name, arity}), do: "#{label}: #{name}/#{arity}"

  defp reason_text(reason) when is_binary(reason), do: reason
  defp reason_text(reason) when is_exception(reason), do: Exception.message(reason)

  defp static_fun({:when, _meta, [head | _guards]}), do: static_fun(head)

  defp static_fun({name, _meta, args}) when is_atom(name) and name != :unquote and is_list(args),
    do: {name, length(args)}

  defp static_fun({name, _meta, context}) when is_atom(name) and name != :unquote and is_atom(context),
    do: {name, 0}

  defp static_fun(_call), do: nil

  @spec reject_dynamic_head!(module()) :: no_return()

  defp reject_dynamic_head!(module) do
    {_owner, attribute, label, _options} = pending(module)
    Helper.Opts.reject!("#{label}: @#{attribute}", "динамическая голова без тела не поддерживается")
  end

  @spec reject_misplaced_def!(module(), Macro.t()) :: no_return()

  defp reject_misplaced_def!(module, call) do
    {_owner, attribute, label, _options} = pending(module)

    case static_fun(call) do
      {name, arity} -> Helper.Opts.reject!("#{label}: #{name}/#{arity}", misplaced(:def, attribute))
      nil -> Helper.Opts.reject!("#{label}: @#{attribute}", misplaced(:def, attribute))
    end
  end

  # ===== отказы объявления =====

  @doc false
  @spec __on_definition__(Macro.Env.t(), atom(), atom(), [Macro.t()], [Macro.t()], Macro.t()) :: :ok

  def __on_definition__(%Macro.Env{module: module}, kind, name, args, _guards, _body) do
    case pending(module) do
      nil ->
        :ok

      {_owner, attribute, label, _options} ->
        Helper.Opts.reject!("#{label}: #{name}/#{length(args)}", misplaced(kind, attribute))
    end

    :ok
  end

  @doc false
  @spec __before_compile__(Macro.Env.t()) :: Macro.t()

  defmacro __before_compile__(%Macro.Env{module: module}) do
    case pending(module) do
      nil ->
        nil

      {_owner, attribute, label, _options} ->
        Helper.Opts.reject!("#{label}: @#{attribute}", "висячий атрибут: за ним нет def")
    end
  end

  # ===== общее =====

  defp pending(module) do
    Enum.find(owners(module), fn {_owner, attribute, _label, _options} ->
      attribute_value(module, attribute) != :none
    end)
  end

  defp attribute_value(module, attribute) do
    if Module.has_attribute?(module, attribute) do
      case Module.get_attribute(module, attribute) do
        @unset -> :none
        value -> {:ok, value}
      end
    else
      :none
    end
  end

  defp misplaced(:def, attribute),
    do: "@#{attribute} стоит над def, раскрытым мимо движка (defdelegate, Kernel.def, тело не do:)"

  defp misplaced(kind, attribute), do: "@#{attribute} стоит над #{kind}: аннотация — только у def"

  defp owners(module) do
    case Module.get_attribute(module, @annotations) do
      nil -> []
      entries -> Enum.reverse(entries)
    end
  end
end
