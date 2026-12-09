defmodule Core.Options do
  @moduledoc """
  Схема опций функции: `use Core.Options` и атрибут `@opts_schema` над `def` (ADR-0086,
  `docs/rules/20-agreements.md`, «Схема опций функции»).

      defmodule Project.Report do
        use Core.Options

        @opts_schema [
          batch_size: [type: :pos_integer, default: 100, doc: "Сколько строк читает пачка."]
        ]
        @doc \"""
        Собрать отчёт.

        ## Опции

        \#{Core.Options.docs(@opts_schema)}
        \"""
        @spec build(module(), keyword()) :: Core.Result.unit()

        def build(source, opts \\\\ []) when is_atom(source) and is_list(opts) do
          batch_size = Keyword.fetch!(opts, :batch_size)
          ...
        end
      end

  `@opts_schema` — схема NimbleOptions; у каждого ключа обязателен `doc:` строкой. Вызов с ключом
  вне схемы или значением не того типа — `ArgumentError` с текстом
  `"<Mod.fun/n>: <сообщение NimbleOptions>"` до входа в тело. В тело приходят проверенные опции,
  дополненные умолчаниями; вызов с `[]` NimbleOptions не проходит — умолчания вычислены при сборке.
  Схема без обязательных ключей проверяет свои умолчания при сборке, поэтому `{:custom, mod, fun,
  args}` в ней ссылается на модуль, собранный раньше вызывающего. Общие custom-типы (Prim, модуль,
  атом, непустая строка) — `Core.Options.Type`.

  ## Подмена `def`

  Механика аннотации над `def` — у `Core.DefAnnotation` (ADR-0102): `use Core.Options` ставит
  движок с атрибутом `@opts_schema` и меткой `Options`, а `Core.Options` — его владелец
  (`c:Core.DefAnnotation.declare/1` и `c:Core.DefAnnotation.wrap/3`). Голова клаузы не меняется:
  паттерны и guards прочих аргументов, домен функции для вывода типов и кадр стека остаются
  авторскими. Тело клаузы оборачивается движком вместе с аннотацией: в этот момент атрибут над
  функцией уже вычислен.

  - Атрибута нет — тело остаётся как есть.
  - Атрибут есть — первым выражением тела последний аргумент перепривязывается проверенным
    значением.

  Схема относится к функции (имя и арность): атрибут ставится перед первой клаузой и действует на
  все её клаузы, следующей функции он не достаётся. Голова без тела (`def f(a, opts \\\\ [])`) уходит
  в `Kernel.def`, а схема над ней объявляется на голове; проверяется полная арность. Неявный `try`
  клаузы (`rescue` / `catch` / `after` / `else` у `def`) проверку не охватывает: отказ вызова не
  ловится телом функции.

  ## Документация

  Схема стоит над `@doc` функции, а описание опций автор вставляет в `@doc` сам:
  `\#{Core.Options.docs(@opts_schema)}`. Видимый `@doc` без этой вставки — `CompileError`, как и
  функция со схемой без `@doc` в модуле, который документирован. Без `@doc` остаются `@impl`
  и функции модуля с `@moduledoc false`; `@doc false` проверку снимает. В `@moduledoc` описания
  опций нет: он остаётся литералом.

  ## Ошибки объявления

  `CompileError`; метку, имя функции и арность добавляет движок. Общие отказы
  `Core.DefAnnotation`:

  - `@opts_schema` над `defp` / `defmacro` / `defmacrop` — «аннотация — только у def»; над
    `defdelegate` и `def`, раскрытым мимо движка, — «раскрыт мимо движка»;
  - `@opts_schema` перед второй и следующей клаузой функции или между головой без тела и первой
    клаузой;
  - висячий `@opts_schema` — за ним нет `def` до конца модуля.

  Отказы `Core.Options`:

  - схема не keyword или некорректна для NimbleOptions; ключ схемы без `doc:` строкой; умолчание
    не проходит свою схему;
  - видимый `@doc` функции со схемой без вставки `docs/1` её схемы; функция со схемой без `@doc`
    и без `@impl` в модуле, у которого `@moduledoc` не `false`;
  - последний аргумент функции со схемой — не переменная или на него стоит guard, кроме
    `is_list/1`.

  Публичный API — `use Core.Options`, `docs/1`, `validate!/3`, `unique!/4`. Подменного
  `Core.Options.def/1,2` нет: `def` один, у `Core.DefAnnotation`; прямой вызов заменяется
  `Kernel.def`.

  Модуль занимает в вызывающем атрибуты `@opts_schema`, `@core_def_annotations` и
  `@core_def_annotation_state`.
  """

  @behaviour Core.DefAnnotation

  alias Core.DefAnnotation.Context
  alias Core.DefAnnotation.Head
  alias Core.Helper

  @label "Options"
  @required_keys ~w()a
  @optional_keys ~w()a
  @expression_keys ~w()a
  @insert_hint "ожидается вставка Core.Options.docs(@opts_schema)"

  # ===== подключение =====

  @doc "Подключить схему опций к `def` модуля."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    Helper.Opts.literal!(opts, @expression_keys, @label)

    Core.DefAnnotation.install(__CALLER__, Core.Options, attribute: :opts_schema, label: "Options")
  end

  # ===== аннотация =====

  @doc false
  @impl true
  @spec declare(Context.t()) :: Core.Result.t(term(), Core.DefAnnotation.reason())

  def declare(%Context{} = ctx) do
    with :ok <- schema_form(ctx.value),
         {:ok, schema} <- new(ctx.value),
         :ok <- documented_keys(schema.schema),
         {:ok, defaults} <- defaults(schema),
         :ok <- documented(ctx.env.module, schema),
         do: {:ok, %{schema: schema, defaults: defaults}}
  end

  @doc false
  @impl true
  @spec wrap(Context.t(), term(), Macro.t()) :: Core.Result.t(Macro.t(), Core.DefAnnotation.reason())

  def wrap(%Context{} = ctx, %{schema: schema, defaults: defaults}, body) do
    var = Head.last_arg(ctx.call)

    with :ok <- options_arg?(ctx.call),
         {:ok, var} <- options_var(var),
         :ok <- options_guard(var, Head.guards(ctx.call)),
         do: checked(generated(var), schema, defaults, ctx, body)
  end

  # ---

  defp schema_form(raw) do
    if Keyword.keyword?(raw) and raw != [],
      do: :ok,
      else: {:error, "@opts_schema: ожидается непустая keyword-схема, получено #{inspect(raw)}"}
  end

  defp new(raw) do
    {:ok, NimbleOptions.new!(raw)}
  rescue
    error in ArgumentError -> {:error, "@opts_schema: #{Exception.message(error)}"}
  end

  defp documented_keys(keys) do
    case undocumented(keys, []) do
      [] -> :ok
      missing -> {:error, "@opts_schema: ключи без doc: строкой: #{inspect(missing)}"}
    end
  end

  defp defaults(%NimbleOptions{schema: schema} = compiled) do
    if Enum.any?(schema, fn {_key, spec} -> spec[:required] end) do
      {:ok, :none}
    else
      case NimbleOptions.validate([], compiled) do
        {:ok, _} = ok -> {:ok, ok}
        {:error, error} -> {:error, "@opts_schema: умолчание: #{Exception.message(error)}"}
      end
    end
  end

  defp documented(module, schema) do
    case Module.get_attribute(module, :doc) do
      {_line, false} ->
        :ok

      {_line, text} when is_binary(text) ->
        if String.contains?(text, NimbleOptions.docs(schema)),
          do: :ok,
          else: {:error, "в @doc нет описания опций: #{@insert_hint}"}

      _none ->
        if Module.get_attribute(module, :impl) in [nil, false] and not hidden?(module),
          do: {:error, "нет @doc с описанием опций: #{@insert_hint}"},
          else: :ok
    end
  end

  defp hidden?(module), do: match?({_line, false}, Module.get_attribute(module, :moduledoc))

  defp options_arg?(call) do
    if Head.args(call) == [],
      do: {:error, "у функции нет аргумента опций"},
      else: :ok
  end

  defp options_var({name, _meta, context} = var)
       when is_atom(name) and name != :_ and is_atom(context),
       do: {:ok, var}

  defp options_var(arg), do: {:error, "опции — переменная, а не паттерн: #{Macro.to_string(arg)}"}

  defp options_guard(var, guards) do
    if Enum.any?(guards, &(not list_guard?(&1, var) and mentions?(&1, var))),
      do: {:error, "на опциях допустим только guard is_list/1"},
      else: :ok
  end

  defp list_guard?({:is_list, _, [arg]}, var), do: same_var?(arg, var)
  defp list_guard?(_guard, _var), do: false

  defp mentions?(guard, var) do
    guard
    |> Macro.prewalk(false, fn node, found -> {node, found or same_var?(node, var)} end)
    |> elem(1)
  end

  defp same_var?({name, _, context}, {name, _, context}) when is_atom(name) and is_atom(context), do: true
  defp same_var?(_node, _var), do: false

  defp checked(var, schema, :none, ctx, body) do
    with {:ok, schema} <- escape(schema) do
      rebinding = quote(do: Core.Options.validate!(unquote(var), unquote(schema), unquote(label(ctx))))
      {:ok, rebind_body(var, rebinding, body)}
    end
  end

  defp checked(var, schema, {:ok, defaults}, ctx, body) do
    with {:ok, schema} <- escape(schema),
         {:ok, defaults} <- escape(defaults) do
      rebinding =
        quote do
          case unquote(var) do
            [] -> unquote(defaults)
            given -> Core.Options.validate!(given, unquote(schema), unquote(label(ctx)))
          end
        end

      {:ok, rebind_body(var, rebinding, body)}
    end
  end

  defp rebind_body(var, checked, body) do
    quote generated: true do
      unquote(generated(var)) = unquote(checked)
      unquote(body)
    end
  end

  defp escape(value) do
    {:ok, Macro.escape(value)}
  rescue
    error in ArgumentError -> {:error, "@opts_schema: схема не сохраняется в коде: #{Exception.message(error)}"}
  end

  defp label(%Context{env: %Macro.Env{module: module}, function: {name, arity}}),
    do: "#{inspect(module)}.#{name}/#{arity}"

  defp generated({name, meta, context}), do: {name, Keyword.put(meta, :generated, true), context}

  # ===== описание =====

  @doc """
  Описание опций схемы `schema` (`NimbleOptions.docs/1`): ключ, тип, умолчание и `doc:` каждого.

  Текст вставляется в `@doc` функции со схемой: `\#{Core.Options.docs(@opts_schema)}`.

  Некорректная схема — `ArgumentError` NimbleOptions; ключ без `doc:` строкой — `ArgumentError`, как
  и у `@opts_schema`: неописанная опция не попадает в контракт.
  """
  @spec docs(keyword()) :: String.t()

  def docs(schema) when is_list(schema) do
    %NimbleOptions{schema: keys} = compiled = NimbleOptions.new!(schema)

    case undocumented(keys, []) do
      [] -> NimbleOptions.docs(compiled)
      missing -> raise ArgumentError, "Core.Options.docs/1: ключи без doc: строкой: #{inspect(missing)}"
    end
  end

  # ===== проверка =====

  @doc """
  Проверить `data` по схеме `schema` и вернуть их с умолчаниями; отказ — `ArgumentError`
  `"<label>: <сообщение NimbleOptions>"`.

  Тот же вызов функция со схемой делает над своими опциями. Явно он нужен для данных в форме опций,
  которые не последний аргумент функции, — элементов позиционного списка; опции самой функции так
  не проверяются: их проверяет `@opts_schema`. Схема собирается один раз — `NimbleOptions.new!/1` в
  атрибуте модуля; `label` называет функцию, отклонившую вызов (`"Mod.fun/2"`).

      @subscribers_schema NimbleOptions.new!(subscribers: [type: {:list, :keyword_list}, doc: "…"])

      Core.Options.validate!([subscribers: subscribers], @subscribers_schema, "Project.Notify.drain/2")
  """
  @spec validate!(term(), NimbleOptions.t(), String.t()) :: keyword()

  def validate!(data, %NimbleOptions{} = schema, label) when is_binary(label) do
    unless Keyword.keyword?(data),
      do: raise(ArgumentError, "#{label}: ожидается keyword-список опций, получено #{inspect(data)}")

    case NimbleOptions.validate(data, schema) do
      {:ok, validated} when is_list(validated) -> validated
      {:error, error} -> raise ArgumentError, "#{label}: #{Exception.message(error)}"
    end
  end

  @doc """
  Проверить, что в `values` нет повторов; повторы — `ArgumentError`
  `"<label>: опция <key> — ожидается <expected>, получено <повторы>"`.

  Проверка после схемы: значения собраны из уже проверенных опций (имена процессов дерева, имена
  подписчиков), а `label` — функция, отклонившая вызов, как в отказе схемы.
  """
  @spec unique!(String.t(), atom(), String.t(), list()) :: :ok

  def unique!(label, key, expected, values) when is_binary(label) and is_list(values) do
    case Enum.uniq(values -- Enum.uniq(values)) do
      [] ->
        :ok

      repeated ->
        raise ArgumentError,
              "#{label}: опция #{inspect(key)} — ожидается #{expected}, получено #{inspect(repeated)}"
    end
  end

  # ===== общее =====

  defp undocumented(schema, path) do
    Enum.flat_map(schema, fn {key, spec} ->
      own =
        if is_binary(spec[:doc]),
          do: [],
          else: [key_path(path, key)]

      nested =
        if is_list(spec[:keys]),
          do: undocumented(spec[:keys], path ++ [key]),
          else: []

      own ++ nested
    end)
  end

  defp key_path([], key), do: key
  defp key_path(path, key), do: path ++ [key]
end
