# Проверки Credo проекта: подключаются через `requires:` в `.credo.exs` (цель `make credo`).
#
# `FunctionExported` — экспорт модуля только через `Core.Helper.Module.exports?/3`:
# `docs/rules/20-agreements.md`, «Экспорт модуля».
#
# `UseOpts` — разбор опций `use` при раскрытии: `docs/rules/20-agreements.md`, «Опции `use`».
#
# `OptsSchema` — опции функции читает схема: `docs/rules/20-agreements.md`, «Схема опций функции».
#
# `ConstantMapPerLine` — пары карты-константы построчно: `docs/rules/20-agreements.md`,
# «Стиль кодирования».
#
# `ShortDo` — `do:`-форма у `if`/`unless`/`with`: `docs/rules/20-agreements.md`, «`do:`-форма».
#
# `Shortdoc` — `@shortdoc` у Mix tasks: `docs/rules/20-agreements.md`, «`@shortdoc`, `@deprecated`, `@since`».

defmodule CredoChecks.FunctionExported do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      `function_exported?/3` и `:erlang.function_exported/3` отвечают только про уже загруженный код:
      ещё не загруженный модуль (ленивая загрузка Mix в dev и test) они молча считают пустым, и
      результат зависит от порядка тестов. Экспорт проверяется через `Core.Helper.Module.exports?/3`,
      который модуль грузит, а при сборке ждёт (`docs/rules/20-agreements.md`, «Экспорт модуля»).
      """
    ]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)
    Credo.Code.prewalk(source_file, &walk/2, ctx).issues
  end

  defp walk({:function_exported?, meta, args} = ast, ctx) when is_nil(args) or length(args) == 3,
    do: {ast, put_issue(ctx, issue_for(ctx, meta, "function_exported?", "function_exported?"))}

  defp walk({{:., _, [{:__aliases__, _, [:Kernel]}, :function_exported?]}, meta, _args} = ast, ctx),
    do: {ast, put_issue(ctx, issue_for(ctx, meta, "Kernel.function_exported?", "function_exported?"))}

  defp walk({{:., _, [:erlang, :function_exported]}, meta, _args} = ast, ctx),
    do: {ast, put_issue(ctx, issue_for(ctx, meta, ":erlang.function_exported", "function_exported"))}

  defp walk(ast, ctx), do: {ast, ctx}

  defp issue_for(ctx, meta, call, trigger) do
    format_issue(ctx,
      message: "#{call} не грузит модуль — Core.Helper.Module.exports?/3",
      trigger: trigger,
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.UseOpts do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      Опции `use` разбираются при раскрытии: пролог `__using__` — `Core.Helper.Opts.expand!/3` →
      `validate!` → `literal!/3` (у обёрток Prim — `Core.Prim.Opts.prepare!`), опция-выражение
      уходит AST-ом в атрибут тела через `<key>!`. Поэтому в модуле с `__using__` нет
      `quote bind_quoted:`, первое употребление `opts` в `__using__` — аргумент пролога, а функций
      ключей (`required_keys/0`, `optional_keys/0`, `expression_keys/0`) нет вне протокола
      `Core.Prim.Wrapper` (`docs/rules/20-agreements.md`, «Опции `use`»; ADR-0085).
      """
    ]

  @key_funs ~w(required_keys optional_keys expression_keys)a
  @wrapper "lib/core/prim/wrapper.ex"
  @prologue [expand!: [:Core, :Helper, :Opts], prepare!: [:Core, :Prim, :Opts]]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)
    ast = SourceFile.ast(source_file)

    issues =
      Enum.flat_map(module_bodies(ast), &builder_issues(&1, ctx)) ++
        key_fun_issues(ast, source_file.filename, ctx)

    Enum.sort_by(issues, & &1.line_no)
  end

  defp module_bodies(ast) do
    {_ast, bodies} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _meta, [_name, [do: body]]} = node, acc -> {node, [own_body(body) | acc]}
        node, acc -> {node, acc}
      end)

    bodies
  end

  defp own_body(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  defp builder_issues(body, ctx) do
    case using_clauses(body) do
      [] -> []
      clauses -> bind_quoted_issues(body, ctx) ++ Enum.flat_map(clauses, &prologue_issues(&1, ctx))
    end
  end

  defp using_clauses(body) do
    {_ast, clauses} =
      Macro.prewalk(body, [], fn
        {:defmacro, _meta, [head, block]} = node, acc ->
          case using_head(head) do
            :none -> {node, acc}
            {param, guards} -> {node, [{param, guards ++ [block]} | acc]}
          end

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(clauses)
  end

  defp using_head({:when, _meta, [head, guard]}) do
    case using_head(head) do
      :none -> :none
      {param, guards} -> {param, [guard | guards]}
    end
  end

  defp using_head({:__using__, meta, [{:\\, _default_meta, [param, _default]}]}),
    do: using_head({:__using__, meta, [param]})

  defp using_head({:__using__, _meta, [param]}), do: {param, []}
  defp using_head(_head), do: :none

  defp bind_quoted_issues(body, ctx) do
    {_ast, issues} =
      Macro.prewalk(body, [], fn
        {:quote, meta, [opts | _rest]} = node, acc when is_list(opts) ->
          if Keyword.keyword?(opts) and Keyword.has_key?(opts, :bind_quoted),
            do: {node, [bind_quoted_issue(ctx, meta) | acc]},
            else: {node, acc}

        node, acc ->
          {node, acc}
      end)

    issues
  end

  defp bind_quoted_issue(ctx, meta) do
    format_issue(ctx,
      message: "quote bind_quoted: в модуле с __using__ — опции разбираются при раскрытии (Core.Helper.Opts)",
      trigger: "quote",
      line_no: meta[:line],
      column: meta[:column]
    )
  end

  defp prologue_issues({{name, _meta, context}, guards_and_block}, ctx) when is_atom(name) and is_atom(context) do
    if String.starts_with?(Atom.to_string(name), "_") do
      []
    else
      case first_use_in(guards_and_block, name) do
        {:bypass, meta} -> [prologue_issue(ctx, meta, name)]
        _prologue_or_none -> []
      end
    end
  end

  defp prologue_issues(_pattern, _ctx), do: []

  defp prologue_issue(ctx, meta, name) do
    format_issue(ctx,
      message:
        "#{name} в __using__ употреблён мимо пролога — Core.Helper.Opts.expand!/3 " <>
          "(у обёрток Prim — Core.Prim.Opts.prepare!)",
      trigger: Atom.to_string(name),
      line_no: meta[:line],
      column: meta[:column]
    )
  end

  defp first_use({name, meta, context}, name) when is_atom(context), do: {:bypass, meta}

  defp first_use({:|>, _meta, [{name, _var_meta, context}, call]} = node, name) when is_atom(context),
    do: prologue_or_walk(call, node, name)

  defp first_use({{:., _dot, _target}, _meta, [{name, _var_meta, context} | _rest]} = node, name)
       when is_atom(context),
       do: prologue_or_walk(node, node, name)

  defp first_use({:=, _meta, [_pattern, value]}, name), do: first_use(value, name)
  defp first_use({form, _meta, args}, name) when is_list(args), do: first_use_in([form | args], name)
  defp first_use({left, right}, name), do: first_use_in([left, right], name)
  defp first_use(list, name) when is_list(list), do: first_use_in(list, name)
  defp first_use(_ast, _name), do: :none

  defp prologue_or_walk(call, {form, _meta, args}, name) do
    if prologue_call?(call), do: :prologue, else: first_use_in([form | args], name)
  end

  defp first_use_in(nodes, name) do
    Enum.reduce_while(nodes, :none, fn node, :none ->
      case first_use(node, name) do
        :none -> {:cont, :none}
        found -> {:halt, found}
      end
    end)
  end

  defp prologue_call?({{:., _dot, [{:__aliases__, _meta, segments}, fun]}, _call_meta, _args}) do
    case Keyword.fetch(@prologue, fun) do
      {:ok, full} -> Enum.take(full, -length(segments)) == segments
      :error -> false
    end
  end

  defp prologue_call?(_call), do: false

  defp key_fun_issues(ast, filename, ctx) do
    if String.ends_with?(filename, @wrapper) do
      []
    else
      {_ast, issues} = Macro.prewalk(ast, [], &key_fun(&1, &2, ctx))
      issues
    end
  end

  defp key_fun({:def, _meta, [head | _body]} = node, acc, ctx) do
    case key_fun_head(head) do
      {name, meta} -> {node, [key_fun_issue(ctx, meta, name) | acc]}
      :none -> {node, acc}
    end
  end

  defp key_fun(node, acc, _ctx), do: {node, acc}

  defp key_fun_head({:when, _meta, [head, _guard]}), do: key_fun_head(head)
  defp key_fun_head({name, meta, args}) when name in @key_funs and args in [nil, []], do: {name, meta}
  defp key_fun_head(_head), do: :none

  defp key_fun_issue(ctx, meta, name) do
    format_issue(ctx,
      message: "#{name}/0 — функция ключей builder'а: ключи — атрибуты модуля (кроме Core.Prim.Wrapper)",
      trigger: Atom.to_string(name),
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.OptsSchema do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      Функция, которая сама читает свои опции, объявляет схему `@opts_schema` над `def` в модуле с
      `use Core.Options`: тогда опечатка в ключе — `ArgumentError`, а не молчаливое умолчание
      (`docs/rules/20-agreements.md`, «Схема опций функции»). Проверка срабатывает на
      `Keyword.validate!(opts, …)` и на чтение `Keyword.get/fetch/fetch!(opts, …)` / `opts[:…]` в
      теле публичной функции без схемы.

      Не срабатывает на обратных вызовах с `@impl`, на функциях, отдающих `opts` целиком дальше, и в
      модулях, которые разбирают опции как данные (`parsers:`).
      """,
      params: [parsers: "Модули разбора опций как данных: опции `use` и объявления, не опции вызова."]
    ],
    param_defaults: [
      parsers: ~w(Core.Helper.Opts Core.Prim.Opts Core.Prim.Wrapper Core.Codec.Plugin.Opts Core.Es.Store.Opts
           Core.Es.Aggregate.Repo.Pg.Snapshot)
    ]

  @reads ~w(get get_lazy fetch fetch! validate validate! has_key?)a
  @transparent ~w(__block__ case cond if unless with fn try receive when and or not ! && || == != === !== ++ -- in)a
  @blocks ~w(do else after rescue catch)a

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)
    parsers = Params.get(params, :parsers, __MODULE__)

    source_file
    |> SourceFile.ast()
    |> modules([])
    |> Enum.reject(fn {name, _body} -> name in parsers end)
    |> Enum.flat_map(fn {_name, body} -> module_issues(body, ctx) end)
    |> Enum.sort_by(& &1.line_no)
  end

  # ---

  defp modules(ast, parent) do
    {_ast, modules} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _meta, [{:__aliases__, _alias, segments}, [do: body]]}, acc ->
          name = parent ++ Enum.map(segments, &segment/1)
          {nil, acc ++ [{Enum.join(name, "."), own_body(body)} | modules(body, name)]}

        node, acc ->
          {node, acc}
      end)

    modules
  end

  defp segment(segment) when is_atom(segment), do: Atom.to_string(segment)
  defp segment(segment), do: Macro.to_string(segment)

  defp own_body(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  defp module_issues(body, ctx) do
    state = %{exempt?: false, exempt: MapSet.new(), helpers: helpers(body), issues: []}
    {_ast, state} = Macro.prewalk(body, state, &form(&1, &2, ctx))
    state.issues
  end

  # Приватные функции модуля: опции, отданные им, остаются в модуле, и их чтение — чтение
  # вызывающего.
  defp helpers(body) do
    {_ast, helpers} =
      Macro.prewalk(body, %{}, fn
        {:quote, _meta, _args}, helpers ->
          {nil, helpers}

        {:defp, _meta, [head, blocks]}, helpers when is_list(blocks) ->
          {nil, Map.update(helpers, fun(head), [{args(head), blocks}], &(&1 ++ [{args(head), blocks}]))}

        node, helpers ->
          {node, helpers}
      end)

    helpers
  end

  # Схема и `@impl` относятся к функции (имя и арность), а не к клаузе: стоят над первой. `def` внутри
  # `quote` — генерируемый код, схема в нём MUST NOT.
  defp form({:quote, _meta, _args}, state, _ctx), do: {nil, state}
  defp form({:@, _meta, [{:opts_schema, _attr, _value}]}, state, _ctx), do: {nil, %{state | exempt?: true}}
  defp form({:@, _meta, [{:impl, _attr, [false]}]} = node, state, _ctx), do: {node, state}
  defp form({:@, _meta, [{:impl, _attr, [_value]}]}, state, _ctx), do: {nil, %{state | exempt?: true}}

  defp form({kind, _meta, [head | blocks]}, state, ctx) when kind in ~w(def defp defmacro defmacrop)a do
    fun = fun(head)
    exempt = if state.exempt?, do: MapSet.put(state.exempt, fun), else: state.exempt
    state = %{state | exempt?: false, exempt: exempt}

    case blocks do
      [blocks] when kind == :def and is_list(blocks) ->
        if MapSet.member?(exempt, fun),
          do: {nil, state},
          else: {nil, %{state | issues: clause_issues(head, blocks, state.helpers, ctx) ++ state.issues}}

      _private_or_head ->
        {nil, state}
    end
  end

  defp form(node, state, _ctx), do: {node, state}

  defp fun({:when, _meta, [head, _guards]}), do: fun(head)
  defp fun({name, _meta, args}) when is_list(args), do: {name, length(args)}
  defp fun({name, _meta, _context}), do: {name, 0}

  defp args({:when, _meta, [head, _guards]}), do: args(head)
  defp args({_name, _meta, args}) when is_list(args), do: Enum.map(args, &param/1)
  defp args(_head), do: []

  defp param({:\\, _meta, [param, _default]}), do: param(param)
  defp param({name, _meta, context}) when is_atom(name) and is_atom(context), do: name
  defp param(_pattern), do: nil

  # Функция, отдающая `opts` целиком дальше (аргументом вызова, в данных результата), опции не
  # читает: ключи проверяет получатель. `Keyword.validate!` — проверка своих ключей и при передаче.
  defp clause_issues(head, blocks, helpers, ctx) do
    if :opts in args(head) do
      env = %{var: :opts, consumer?: false, helpers: helpers, seen: MapSet.new(), site: nil}
      uses = walk_each(Keyword.values(blocks), env, %{reads: [], passed?: false})

      uses.reads
      |> Enum.reverse()
      |> Enum.filter(fn {_meta, fun} -> not uses.passed? or fun in ~w(validate validate!)a end)
      |> Enum.take(1)
      |> Enum.map(fn {meta, _fun} -> issue(ctx, meta) end)
    else
      []
    end
  end

  # `consumer?` — узел стоит внутри аргументов вызова или литерала данных: голая переменная опций
  # здесь уходит дальше целиком. Управляющие формы и правка через `Keyword.*` её не отдают. `site` —
  # место передачи опций в приватную функцию: чтение внутри неё отмечается там.
  defp walk({:|>, _meta, [left, {call, meta, args}]}, env, acc) when is_list(args),
    do: walk({call, meta, [left | args]}, env, acc)

  defp walk({{:., _dot, [{:__aliases__, _alias, [:Keyword]}, fun]}, _call, [{var, meta, context} | rest]}, env, acc)
       when var == env.var and fun in @reads and is_atom(context),
       do: walk_each(rest, env, read(acc, env, meta, fun))

  defp walk({{:., _dot, [Access, :get]}, _call, [{var, meta, context} | rest]}, env, acc)
       when var == env.var and is_atom(context),
       do: walk_each(rest, env, read(acc, env, meta, :get))

  defp walk({{:., _dot, [{:__aliases__, _alias, [:Keyword]}, _fun]}, _call, args}, env, acc),
    do: walk_each(args, env, acc)

  defp walk({var, _meta, context}, env, acc) when var == env.var and is_atom(context),
    do: %{acc | passed?: acc.passed? or env.consumer?}

  defp walk({:quote, _meta, args}, env, acc) do
    {_ast, unquoted} =
      Macro.prewalk(args, [], fn
        {:unquote, _meta, [value]}, unquoted -> {nil, [value | unquoted]}
        node, unquoted -> {node, unquoted}
      end)

    walk_each(unquoted, %{env | consumer?: true}, acc)
  end

  defp walk({form, _meta, [_pattern, value]}, env, acc) when form in ~w(= <- ->)a, do: walk(value, env, acc)

  defp walk({form, _meta, args}, env, acc) when form in @transparent and is_list(args),
    do: Enum.reduce(args, acc, &walk_control(&1, env, &2))

  defp walk({name, _meta, args} = call, env, acc) when is_atom(name) and is_list(args) do
    case Map.fetch(env.helpers, {name, length(args)}) do
      {:ok, clauses} -> walk_helper(call, clauses, env, acc)
      :error -> walk_each(args, %{env | consumer?: true}, acc)
    end
  end

  defp walk({_form, _meta, args}, env, acc) when is_list(args), do: walk_each(args, %{env | consumer?: true}, acc)
  defp walk({left, right}, env, acc), do: walk_each([left, right], %{env | consumer?: true}, acc)
  defp walk(list, env, acc) when is_list(list), do: walk_each(list, %{env | consumer?: true}, acc)
  defp walk(_ast, _env, acc), do: acc

  defp walk_control(list, env, acc) when is_list(list), do: Enum.reduce(list, acc, &walk_control(&1, env, &2))
  defp walk_control({key, value}, env, acc) when key in @blocks, do: walk_control(value, env, acc)
  defp walk_control(ast, env, acc), do: walk(ast, env, acc)

  defp walk_each(nodes, env, acc), do: Enum.reduce(nodes, acc, &walk(&1, env, &2))

  # Опции, отданные приватной функции голой переменной, читаются её телом: оно разбирается с
  # переменной её параметра, а результат вызова уходит туда же, куда уходил бы сам вызов.
  defp walk_helper({name, _meta, args}, clauses, env, acc) do
    fun = {name, length(args)}
    {given, rest} = Enum.split_with(Enum.with_index(args), fn {arg, _index} -> var?(arg, env.var) end)
    acc = walk_each(Enum.map(rest, &elem(&1, 0)), %{env | consumer?: true}, acc)

    if MapSet.member?(env.seen, fun) do
      acc
    else
      env = %{env | seen: MapSet.put(env.seen, fun)}

      for {{_var, meta, _context}, index} <- given,
          {params, blocks} <- clauses,
          param = Enum.at(params, index),
          param != nil,
          reduce: acc,
          do: (acc -> walk_each(Keyword.values(blocks), %{env | var: param, site: env.site || meta}, acc))
    end
  end

  defp var?({var, _meta, context}, var) when is_atom(context), do: true
  defp var?(_ast, _var), do: false

  defp read(acc, env, meta, fun), do: %{acc | reads: [{env.site || meta, fun} | acc.reads]}

  defp issue(ctx, meta) do
    format_issue(ctx,
      message: "opts читается мимо схемы — @opts_schema над def (use Core.Options) либо опции насквозь",
      trigger: "opts",
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.UseOptsPerLine do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    explanations: [
      check: """
      В `use` каждая опция стоит на отдельной строке (`docs/rules/20-agreements.md`, «Стиль
      кодирования»), в том числе единственная: опции `use` — объявление модуля, и построчно они
      читаются как таблица. Ни одна опция не стоит в строке `use`; `use` без опций — норма.
      """
    ]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)

    {:ok, ast} =
      source_file
      |> SourceFile.source()
      |> Code.string_to_quoted(columns: true, literal_encoder: &{:ok, {:__block__, &2, [&1]}})

    {_ast, issues} = Macro.prewalk(ast, [], &walk(&1, &2, ctx))
    Enum.reverse(issues)
  end

  # ---

  defp walk({:use, meta, [_module, opts]} = node, issues, ctx) do
    if opts_on_own_line?(opts, meta[:line]),
      do: {node, issues},
      else: {node, [issue(ctx, meta) | issues]}
  end

  defp walk(node, issues, _ctx), do: {node, issues}

  defp opts_on_own_line?(opts, use_line) do
    case keyword(opts) do
      [] ->
        expr_line(opts) != use_line

      pairs ->
        lines = Enum.map(pairs, &key_line/1)
        use_line not in lines and length(Enum.uniq(lines)) == length(lines)
    end
  end

  defp expr_line({_expr, meta, _args}) when is_list(meta), do: Keyword.get(meta, :line)
  defp expr_line(_node), do: nil

  defp keyword({:__block__, _meta, [list]}) when is_list(list), do: keyword(list)
  defp keyword(list) when is_list(list), do: Enum.filter(list, &match?({{:__block__, _meta, [_key]}, _value}, &1))
  defp keyword(_opts), do: []

  defp key_line({{:__block__, meta, [_key]}, _value}), do: meta[:line]

  defp issue(ctx, meta) do
    format_issue(ctx,
      message: "опции use — каждая на отдельной строке, не в строке use",
      trigger: "use",
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.ConstantMapPerLine do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    explanations: [
      check: """
      Литеральная карта — непосредственное значение атрибута модуля — с более чем одной парой
      стоит по паре на строке (`docs/rules/20-agreements.md`, «Карты-константы»): карта читается
      как таблица. Одна пара MAY стоять в строке атрибута. Вне области `@type` / `@typep` /
      `@opaque` / `@spec` / `@callback`, структуры `%Mod{...}`, pattern-карты и карты внутри
      списков, keyword-списков и `for`.
      """
    ]

  @typespecs ~w(type typep opaque spec callback)a

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)

    {:ok, ast} =
      source_file
      |> SourceFile.source()
      |> Code.string_to_quoted(columns: true, literal_encoder: &{:ok, {:__block__, &2, [&1]}})

    {_ast, issues} = Macro.prewalk(ast, [], &walk(&1, &2, ctx))
    Enum.reverse(issues)
  end

  # ---

  defp walk({:@, _meta, [{name, _name_meta, [value]}]} = node, issues, ctx) when name not in @typespecs do
    case literal_map(value) do
      {map_meta, pairs} ->
        if shared_line?(pairs), do: {node, [issue(ctx, name, map_meta) | issues]}, else: {node, issues}

      :not_map ->
        {node, issues}
    end
  end

  defp walk(node, issues, _ctx), do: {node, issues}

  # Только непосредственное значение атрибута: вложенные карты и карты в списках не обходятся.
  defp literal_map({:%{}, meta, pairs}) do
    if length(pairs) > 1 and Enum.all?(pairs, &match?({_, _}, &1)), do: {meta, pairs}, else: :not_map
  end

  defp literal_map(_value), do: :not_map

  # Пара стоит на строке своего ключа: с `literal_encoder` ключ несёт мету и в keyword-форме.
  defp shared_line?(pairs) do
    lines = Enum.map(pairs, fn {key, _value} -> key_line(key) end)
    length(Enum.uniq(lines)) < length(lines)
  end

  defp key_line({_key, meta, _args}) when is_list(meta), do: meta[:line]
  defp key_line(_key), do: nil

  defp issue(ctx, name, meta) do
    format_issue(ctx,
      message:
        "пары карты @#{name} — каждая пара на отдельной строке " <>
          "(docs/rules/20-agreements.md, «Карты-константы»)",
      trigger: "%{",
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.EnumValuesTable do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    explanations: [
      check: """
      Каждое значение `Core.Enum` описано строкой таблицы `| Значение | … |` в `@moduledoc` своего
      модуля, первая ячейка — значение в форме `inspect/1` в обратных кавычках (`` `:in_work` ``):
      `docs/rules/11-domain.md`, «Описание значений в `@moduledoc`». Значения берутся из литерала
      `values:` / ключей `codes:`; `values:` или `@moduledoc` не литералом — модуль пропускается.
      """
    ]

  @values_header "Значение"

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)

    {_ast, issues} =
      Macro.prewalk(SourceFile.ast(source_file), [], fn
        {:defmodule, _meta, [_name, [do: body]]} = node, acc -> {node, module_issues(own_body(body), ctx) ++ acc}
        node, acc -> {node, acc}
      end)

    Enum.sort_by(issues, & &1.line_no)
  end

  # ---

  defp own_body(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  defp module_issues(body, ctx) do
    with {meta, opts} <- enum_use(body),
         {:ok, values} <- values(opts),
         {:ok, doc} <- moduledoc(body) do
      cells = table_cells(doc)

      case Enum.reject(values, &(cell(&1) in cells)) do
        [] -> []
        missing -> [issue(ctx, meta, missing)]
      end
    else
      _skip -> []
    end
  end

  defp enum_use(body) do
    {_ast, found} =
      Macro.prewalk(body, nil, fn
        {:use, meta, [{:__aliases__, _alias, [:Core, :Enum]}, opts]} = node, nil when is_list(opts) ->
          {node, {meta, opts}}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp values(opts) do
    case {Keyword.get(opts, :values), Keyword.get(opts, :codes)} do
      {values, nil} -> atoms(values)
      {nil, {:%{}, _meta, pairs}} -> atoms(Enum.map(pairs, &elem(&1, 0)))
      _other -> :skip
    end
  end

  defp atoms({:sigil_w, _meta, [{:<<>>, _bin, [words]}, ~c"a"]}) when is_binary(words),
    do: {:ok, Enum.map(String.split(words), &String.to_atom/1)}

  defp atoms(list) when is_list(list) do
    if Enum.all?(list, &is_atom/1), do: {:ok, list}, else: :skip
  end

  defp atoms(_values), do: :skip

  defp moduledoc(body) do
    {_ast, doc} =
      Macro.prewalk(body, {:ok, ""}, fn
        {:@, _meta, [{:moduledoc, _attr, [doc]}]} = node, _acc -> {node, doc_text(doc)}
        node, acc -> {node, acc}
      end)

    doc
  end

  defp doc_text(doc) when is_binary(doc), do: {:ok, doc}
  defp doc_text({:sigil_S, _meta, [{:<<>>, _bin, [doc]}, _mods]}) when is_binary(doc), do: {:ok, doc}
  defp doc_text(false), do: {:ok, ""}
  defp doc_text(_doc), do: :skip

  defp table_cells(doc) do
    doc
    |> String.split("\n")
    |> Enum.chunk_by(&table_line?/1)
    |> Enum.filter(&values_table?/1)
    |> Enum.flat_map(fn [_header, _separator | rows] -> Enum.map(rows, &first_cell/1) end)
  end

  defp values_table?([header, _separator | _rows]), do: table_line?(header) and first_cell(header) == @values_header
  defp values_table?(_lines), do: false

  defp table_line?(line), do: String.starts_with?(String.trim_leading(line), "|")

  defp first_cell(line), do: String.trim(Enum.at(String.split(line, "|", parts: 3), 1, ""))

  defp cell(value), do: "`#{inspect(value)}`"

  defp issue(ctx, meta, missing) do
    format_issue(ctx,
      message:
        "значения Core.Enum без строки таблицы | Значение | в @moduledoc: " <>
          Enum.map_join(missing, ", ", &cell/1),
      trigger: "use",
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.ShortDo do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    explanations: [
      check: """
      Тело блока — одна физическая строка, каждый блок (`do:`, `else:`) стоит со своей строки под
      шапкой; тело не помещается или занимает больше строки — блок `do … end`; блок, который
      помещается в `do: <тело>`, сворачивается (`docs/rules/20-agreements.md`, «`do:`-форма»).
      Область — `if`, `unless`, `with`; `def …, do: …` норме не подчиняется, но `if`/`unless`/`with`
      в теле такой функции — подчиняется.
      """,
      params: [line_length: "Предел длины строки: `do: <тело>` вместе с отступом."]
    ],
    param_defaults: [line_length: 120]

  @forms ~w(if unless with)a
  @blocks ~w(do else)a
  @rule "docs/rules/20-agreements.md, «`do:`-форма»"

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)
    source = SourceFile.source(source_file)

    {ast, comments} =
      Code.string_to_quoted_with_comments!(source,
        columns: true,
        token_metadata: true,
        literal_encoder: &{:ok, {:__block__, &2, [&1]}}
      )

    env = %{
      ctx: ctx,
      comments: comments,
      lines: lines(source),
      max: Params.get(params, :line_length, __MODULE__)
    }

    ast
    |> scan(env, [])
    |> Enum.sort_by(& &1.line_no)
  end

  # ---

  defp lines(source), do: List.to_tuple(String.split(source, "\n"))

  # Захват `&if(...)` — вне области: форма захвата не переписывается в блок.
  defp scan({:&, _meta, _args}, _env, issues), do: issues

  defp scan({form, _meta, args} = node, env, issues) when form in @forms and is_list(args) do
    issues =
      case issue(node, env) do
        nil -> issues
        issue -> [issue | issues]
      end

    scan(args, env, issues)
  end

  defp scan({_form, _meta, args}, env, issues) when is_list(args), do: scan(args, env, issues)
  defp scan({left, right}, env, issues), do: scan([left, right], env, issues)
  defp scan(list, env, issues) when is_list(list), do: Enum.reduce(list, issues, &scan(&1, env, &2))
  defp scan(_ast, _env, issues), do: issues

  defp issue({form, meta, args}, env) do
    with kw when is_list(kw) <- List.last(args),
         entries when entries != [] <- block_entries(kw),
         true <- Enum.any?(entries, &(elem(&1, 0) == :do)) do
      if Keyword.has_key?(meta, :do),
        do: block_issue(form, meta, entries, indent(form, meta), env),
        else: keyword_issue(form, meta, entries, env)
    else
      _no_blocks -> nil
    end
  end

  # Ключ блока: с `literal_encoder` это `{:__block__, meta, [key]}` — линия ключа доступна.
  defp block_entries(kw) do
    Enum.flat_map(kw, fn
      {{:__block__, meta, [key]}, value} when key in @blocks -> [{key, value, meta[:line]}]
      {key, value} when is_atom(key) -> if key in @blocks, do: [{key, value, nil}], else: []
      _other -> []
    end)
  end

  # Короткая форма: каждый блок — со своей строки под шапкой, тело — на строке ключа, одной строкой.
  defp keyword_issue(form, meta, entries, env) do
    header = meta[:line]

    blocks =
      Enum.map(entries, fn {key, value, key_line} ->
        {start, last} = range(value)
        %{key: key, key_line: key_line, start: start, last: last}
      end)

    cond do
      block = Enum.find(blocks, &(&1.key_line == header)) ->
        keyword_message(env, form, meta, "#{block.key}: — со своей строки под шапкой")

      block = shared_line(blocks) ->
        keyword_message(env, form, meta, "#{block.key}: — каждый блок со своей строки")

      block = Enum.find(blocks, &(&1.start != &1.last)) ->
        keyword_message(env, form, meta, "#{block.key}: тело — одной строкой; не помещается — блок `do … end`")

      block = Enum.find(blocks, &(&1.start != &1.key_line)) ->
        keyword_message(env, form, meta, "#{block.key}: тело — на строке ключа, перенос под `do:` запрещён")

      block = Enum.find(blocks, &overflow?(&1, env)) ->
        keyword_message(env, form, meta, "#{block.key}: тело не помещается — блок `do … end`")

      true ->
        nil
    end
  end

  # Физическая строка ключа вместе с отступом длиннее предела — короткая форма не помещается.
  defp overflow?(%{key_line: key_line}, env) when is_integer(key_line),
    do: String.length(line_text(env.lines, key_line)) > env.max

  defp overflow?(_block, _env), do: false

  # Блочная форма: свёртке подлежит только целиком — все блоки, каждое тело одной строкой.
  defp block_issue(form, meta, entries, indent, env) do
    do_line = get_in(meta, [:do, :line])
    end_line = get_in(meta, [:end, :line])

    if comment_inside?(env.comments, do_line, end_line) do
      nil
    else
      if Enum.all?(entries, &foldable?(&1, indent, env)) do
        keyword_message(env, form, meta, "блок помещается в `do:`-форму — свернуть")
      end
    end
  end

  # Отступ продолжения после `mix format`: у `with` ключи выровнены по первому клаузу, у `if`/`unless` — +2.
  defp indent(:with, meta), do: (meta[:column] || 1) + 4
  defp indent(_form, meta), do: (meta[:column] || 1) + 1

  defp foldable?({key, value, key_line}, indent, env) when is_integer(key_line) do
    {start, last} = range(value)

    start == last and start == key_line + 1 and candidate_length(key, value, start, indent, env) <= env.max
  end

  defp foldable?(_entry, _indent, _env), do: false

  # Значение-клауз `else` в короткой форме стоит в скобках: `else: (error -> error)`.
  defp candidate_length(key, value, line, indent, env) do
    body = line_text(env.lines, line) |> String.trim()
    prefix = if key == :do, do: "do: ", else: "#{key}: "
    parens = if arrow?(value), do: 2, else: 0

    indent + String.length(prefix) + String.length(body) + parens
  end

  defp arrow?({:->, _meta, _args}), do: true
  defp arrow?([{:->, _meta, _args}]), do: true
  defp arrow?(_value), do: false

  defp shared_line(blocks) do
    counts = Enum.frequencies_by(blocks, & &1.key_line)

    Enum.find(blocks, &(is_integer(&1.key_line) and counts[&1.key_line] > 1))
  end

  defp comment_inside?(comments, from, to) when is_integer(from) and is_integer(to),
    do: Enum.any?(comments, &(&1.line > from and &1.line < to))

  defp comment_inside?(_comments, _from, _to), do: false

  # Границы выражения: мета всех узлов поддерева — линия, конец выражения, скобки, `end`.
  defp range(ast) do
    {_ast, {first, last}} =
      Macro.prewalk(ast, {nil, nil}, fn node, {first, last} ->
        meta = meta(node)
        line = meta[:line]

        if is_integer(line) do
          top =
            Enum.max([
              line,
              get_in(meta, [:end_of_expression, :line]) || 0,
              get_in(meta, [:end, :line]) || 0,
              get_in(meta, [:closing, :line]) || 0
            ])

          {node, {if(is_nil(first), do: line, else: first), max(last || line, top)}}
        else
          {node, {first, last}}
        end
      end)

    {first, last}
  end

  defp meta({_form, meta, _args}) when is_list(meta), do: meta
  defp meta(_ast), do: []

  defp line_text(lines, line) when is_integer(line) and line > 0 and line <= tuple_size(lines),
    do: elem(lines, line - 1)

  defp line_text(_lines, _line), do: ""

  defp keyword_message(env, form, meta, text) do
    format_issue(env.ctx,
      message: "#{text} (#{@rule})",
      trigger: Atom.to_string(form),
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end

defmodule CredoChecks.Shortdoc do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    explanations: [
      check: """
      У каждой Mix task в `lib/mix/tasks/**` есть `@shortdoc`: без него `mix help` показывает задачу
      без краткого описания (`docs/rules/20-agreements.md`, «`@shortdoc`, `@deprecated`, `@since`»).
      """
    ]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    if task_file?(source_file.filename) do
      ctx = Context.build(source_file, params, __MODULE__)

      source_file
      |> SourceFile.ast()
      |> module_issues(ctx)
    else
      []
    end
  end

  # ---

  defp task_file?(filename), do: String.contains?(filename, "lib/mix/tasks/")

  defp module_issues(ast, ctx) do
    {_ast, issues} =
      Macro.prewalk(ast, [], fn
        {:defmodule, meta, [_name, [do: body]]} = node, issues ->
          if mix_task?(body) and not shortdoc?(body),
            do: {node, [issue(ctx, meta) | issues]},
            else: {node, issues}

        node, issues ->
          {node, issues}
      end)

    Enum.reverse(issues)
  end

  # Модуль — Mix task только с `use Mix.Task`: по пути модуль может лежать в `lib/mix/tasks/`
  # и не быть задачей.
  defp mix_task?(body) do
    {_ast, found?} =
      Macro.prewalk(body, false, fn
        {:defmodule, _meta, _args}, found? -> {nil, found?}
        {:use, _meta, [{:__aliases__, _, [:Mix, :Task]} | _]}, _found? -> {nil, true}
        node, found? -> {node, found?}
      end)

    found?
  end

  # `@shortdoc` вложенного модуля родителю не принадлежит.
  defp shortdoc?(body) do
    {_ast, found?} =
      Macro.prewalk(body, false, fn
        {:defmodule, _meta, _args}, found? -> {nil, found?}
        {:@, _meta, [{:shortdoc, _attr, [_value]}]}, _found? -> {nil, true}
        node, found? -> {node, found?}
      end)

    found?
  end

  defp issue(ctx, meta) do
    format_issue(ctx,
      message:
        "Mix task без @shortdoc — mix help не покажет краткое описание " <>
          "(docs/rules/20-agreements.md, «`@shortdoc`, `@deprecated`, `@since`»)",
      trigger: "defmodule",
      line_no: meta[:line],
      column: meta[:column]
    )
  end
end
