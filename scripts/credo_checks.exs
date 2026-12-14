# Проверки Credo проекта: подключаются через `requires:` в `.credo.exs` (цель `make credo`).
#
# `FunctionExported` — экспорт модуля только через `Core.Helper.Module.exports?/3`:
# `docs/rules/20-agreements.md`, «Экспорт модуля».
#
# `UseOpts` — разбор опций `use` при раскрытии: `docs/rules/20-agreements.md`, «Опции `use`».
#
# `OptsSchema` — опции функции читает схема: `docs/rules/20-agreements.md`, «Схема опций функции».
#
# `StartLinkOpts` — опции процесса объявляет схема над `start_link/1`:
# `docs/rules/17-otp-concurrency.md`, «`init/1`».
#
# `OptsDisable` — подавление проверок опций комментарием `# credo:disable-*` запрещено:
# `docs/rules/app/20-agreements.md`, «Схема опций и ратчет».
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

  alias CredoChecks.Def

  use Credo.Check,
    run_on_all: true,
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
      """,
      params: [
        wrapper: """
        Путь файла обёртки Prim: в нём функции ключей — протокол `Core.Prim.Wrapper`; в остальных
        файлах `required_keys/0`, `optional_keys/0`, `expression_keys/0` — нарушение.
        """,
        prologue: """
        Пролог `__using__`: функции разбора опций и модули, где они определены, — пары
        `fun: [Модуль, …]`. Первое употребление `opts` мимо этого набора — нарушение.
        """,
        ignore: """
        Существующие нарушения, которые проверка не сообщает: строки `"path:fun/arity"`. Путь —
        конец пути файла (`lib/…`, `fixtures/consumer/lib/…`) и сверяется с путём от корня конфига:
        запись, подходящая нескольким файлам, разрешается более длинным путём. Запись без
        нарушения — отказ проверки; запись без целевого файла сообщается один раз, в первом по
        имени файле.
        """
      ]
    ],
    param_defaults: [
      wrapper: "lib/core/prim/wrapper.ex",
      prologue: [expand!: [:Core, :Helper, :Opts], prepare!: [:Core, :Prim, :Opts]],
      ignore: []
    ]

  @key_funs ~w(required_keys optional_keys expression_keys)a
  @defs ~w(def defp defmacro defmacrop)a

  @impl true
  def run_on_all_source_files(exec, source_files, params) do
    CredoChecks.Ignore.run(exec, source_files, params,
      check: __MODULE__,
      analysis: &analysis/2,
      issue: &Def.issue/2
    )
  end

  # ---

  defp analysis(source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__, %{check: __MODULE__})
    wrapper = Params.get(params, :wrapper, __MODULE__)
    wrapper? = String.ends_with?(source_file.filename, wrapper)

    {violations, functions} =
      source_file
      |> SourceFile.ast()
      |> module_bodies()
      |> Enum.reduce({[], %{}}, fn body, {violations, functions} ->
        {body_violations, body_functions} = module_issues(body, params, wrapper?)
        {body_violations ++ violations, Map.merge(functions, body_functions)}
      end)

    %{
      ctx: ctx,
      violations: Enum.sort_by(violations, fn {_fun, meta} -> {meta[:line], meta[:column]} end),
      functions: functions
    }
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

  defp module_issues(body, params, wrapper?) do
    clauses = using_clauses(body)
    prologue = Params.get(params, :prologue, __MODULE__)

    state = %{
      builder?: clauses != [],
      wrapper: wrapper_module(Params.get(params, :wrapper, __MODULE__)),
      wrapper?: wrapper?,
      stack: [],
      functions: %{},
      violations: Enum.flat_map(clauses, &prologue_violations(&1, prologue))
    }

    {_ast, state} = Macro.traverse(body, state, &pre_visit/2, &post_visit/2)
    {state.violations, state.functions}
  end

  # `bind_quoted` — только в модуле с `__using__`; нарушение принадлежит объемлющей функции.
  defp pre_visit({:quote, meta, [opts | _rest]} = node, %{builder?: true} = state) when is_list(opts) do
    if Keyword.keyword?(opts) and Keyword.has_key?(opts, :bind_quoted) do
      {node, add_violation(state, enclosing_fun(state), bind_quoted_meta(meta))}
    else
      {node, state}
    end
  end

  defp pre_visit({kind, _meta, [head | blocks]} = node, state) when kind in @defs and is_list(blocks) do
    fun = name_arity(head)

    state = %{
      state
      | stack: [fun | state.stack],
        functions: Map.put_new(state.functions, fun, head_meta(head))
    }

    {node, key_fun_violation(state, head, kind)}
  end

  defp pre_visit(node, state), do: {node, state}

  defp post_visit({kind, _meta, [_head | blocks]} = node, state) when kind in @defs and is_list(blocks),
    do: {node, %{state | stack: tl(state.stack)}}

  defp post_visit(node, state), do: {node, state}

  defp add_violation(state, fun, meta), do: %{state | violations: [{fun, meta} | state.violations]}

  defp enclosing_fun(%{stack: [fun | _]}), do: fun
  defp enclosing_fun(_state), do: {"__module__", 0}

  defp name_arity({:when, _meta, [head, _guards]}), do: name_arity(head)
  defp name_arity({name, _meta, args}) when is_atom(name) and is_list(args), do: {Atom.to_string(name), length(args)}
  defp name_arity({name, _meta, _context}) when is_atom(name), do: {Atom.to_string(name), 0}
  defp name_arity(_head), do: {"__dynamic__", 0}

  defp head_meta({:when, _meta, [head, _guards]}), do: head_meta(head)
  defp head_meta({_name, meta, _context}), do: meta
  defp head_meta(_head), do: []

  defp bind_quoted_meta(meta) do
    [
      line: meta[:line],
      column: meta[:column],
      trigger: "quote",
      message: "quote bind_quoted: в модуле с __using__ — опции разбираются при раскрытии (Core.Helper.Opts)"
    ]
  end

  defp wrapper_module(path) do
    path
    |> String.replace_prefix("lib/", "")
    |> String.replace_suffix(".ex", "")
    |> String.split("/")
    |> Enum.map_join(".", &Macro.camelize/1)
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

  defp prologue_violations({{name, _meta, context}, guards_and_block}, prologue)
       when is_atom(name) and is_atom(context) do
    if String.starts_with?(Atom.to_string(name), "_") do
      []
    else
      case first_use_in(guards_and_block, name, prologue) do
        {:bypass, meta} -> [{using_fun(), prologue_meta(meta, name, prologue)}]
        _prologue_or_none -> []
      end
    end
  end

  defp prologue_violations(_pattern, _prologue), do: []

  defp using_fun, do: {"__using__", 1}

  defp prologue_meta(meta, name, prologue) do
    [
      line: meta[:line],
      column: meta[:column],
      trigger: Atom.to_string(name),
      message: "#{name} в __using__ употреблён мимо пролога — #{prologue_text(prologue)}"
    ]
  end

  defp prologue_text(prologue),
    do: Enum.map_join(prologue, ", ", fn {fun, segments} -> "#{Enum.join(segments, ".")}.#{fun}/3" end)

  defp first_use({name, meta, context}, name, _prologue) when is_atom(context), do: {:bypass, meta}

  defp first_use({:|>, _meta, [{name, _var_meta, context}, call]} = node, name, prologue) when is_atom(context),
    do: prologue_or_walk(call, node, name, prologue)

  defp first_use({{:., _dot, _target}, _meta, [{name, _var_meta, context} | _rest]} = node, name, prologue)
       when is_atom(context),
       do: prologue_or_walk(node, node, name, prologue)

  defp first_use({:=, _meta, [_pattern, value]}, name, prologue), do: first_use(value, name, prologue)

  defp first_use({form, _meta, args}, name, prologue) when is_list(args),
    do: first_use_in([form | args], name, prologue)

  defp first_use({left, right}, name, prologue), do: first_use_in([left, right], name, prologue)
  defp first_use(list, name, prologue) when is_list(list), do: first_use_in(list, name, prologue)
  defp first_use(_ast, _name, _prologue), do: :none

  defp prologue_or_walk(call, {form, _meta, args}, name, prologue) do
    if prologue_call?(call, prologue), do: :prologue, else: first_use_in([form | args], name, prologue)
  end

  defp first_use_in(nodes, name, prologue) do
    Enum.reduce_while(nodes, :none, fn node, :none ->
      case first_use(node, name, prologue) do
        :none -> {:cont, :none}
        found -> {:halt, found}
      end
    end)
  end

  defp prologue_call?({{:., _dot, [{:__aliases__, _meta, segments}, fun]}, _call_meta, _args}, prologue) do
    case Keyword.fetch(prologue, fun) do
      {:ok, full} -> Enum.take(full, -length(segments)) == segments
      :error -> false
    end
  end

  defp prologue_call?(_call, _prologue), do: false

  defp key_fun_violation(state, _head, kind) when kind != :def, do: state
  defp key_fun_violation(%{wrapper?: true} = state, _head, _kind), do: state

  defp key_fun_violation(state, head, _kind) do
    case key_fun_head(head) do
      {name, meta} -> add_violation(state, {Atom.to_string(name), 0}, key_fun_meta(state, meta, name))
      :none -> state
    end
  end

  defp key_fun_head({:when, _meta, [head, _guard]}), do: key_fun_head(head)
  defp key_fun_head({name, meta, args}) when name in @key_funs and args in [nil, []], do: {name, meta}
  defp key_fun_head(_head), do: :none

  defp key_fun_meta(state, meta, name) do
    [
      line: meta[:line],
      column: meta[:column],
      trigger: Atom.to_string(name),
      message: "#{name}/0 — функция ключей builder'а: ключи — атрибуты модуля (кроме #{state.wrapper})"
    ]
  end
end

defmodule CredoChecks.Ignore do
  @moduledoc false

  alias Credo.Check.Params
  alias Credo.Execution.ExecutionIssues
  alias Credo.Issue
  alias Credo.IssueMeta
  alias Credo.SourceFile

  @entry ~r/\A(?<path>.+):(?<fun>[a-zA-Z_][a-zA-Z0-9_?!]*)\/(?<arity>\d+)\z/

  @type fun :: {String.t(), non_neg_integer()}
  @type analysis :: %{
          ctx: term(),
          violations: [{fun(), keyword()}],
          functions: %{fun() => keyword()}
        }

  @spec run(Credo.Execution.t(), [SourceFile.t()], keyword(), keyword()) :: :ok

  def run(exec, source_files, params, opts) do
    analysis = Keyword.fetch!(opts, :analysis)
    issue = Keyword.fetch!(opts, :issue)
    check = Keyword.fetch!(opts, :check)

    analyses = Map.new(source_files, &{&1.filename, analysis.(&1, params)})
    entries = ignore_entries(params, check, source_files)

    orphan_host =
      source_files
      |> Enum.map(& &1.filename)
      |> Enum.min(fn -> nil end)

    issues =
      source_files
      |> Enum.sort_by(& &1.filename)
      |> Enum.flat_map(&file_issues(&1, orphan_host, analyses, entries, params, check, issue))

    ExecutionIssues.append(exec, issues)
    :ok
  end

  # ---

  defp file_issues(file, orphan_host, analyses, entries, params, check, issue) do
    analysis = Map.fetch!(analyses, file.filename)
    matched = Enum.filter(entries, &(&1.target == file.filename))
    violated = MapSet.new(analysis.violations, &elem(&1, 0))

    covered =
      Enum.filter(matched, fn entry ->
        Map.has_key?(analysis.functions, entry.fun) and MapSet.member?(violated, entry.fun)
      end)

    covered_funs = MapSet.new(covered, & &1.fun)

    violations =
      analysis.violations
      |> Enum.reject(fn {fun, _meta} -> MapSet.member?(covered_funs, fun) end)
      |> Enum.map(fn {_fun, meta} -> issue.(analysis.ctx, meta) end)

    violations ++
      stale_issues(file, matched -- covered, analysis.functions, params, check) ++
      orphan_issues(file, orphan_host, entries, params, check)
  end

  defp stale_issues(file, entries, functions, params, check) do
    Enum.map(entries, fn entry ->
      case Map.fetch(functions, entry.fun) do
        {:ok, meta} -> stale_issue(file, params, check, entry, "нарушения нет", meta[:line] || 1)
        :error -> stale_issue(file, params, check, entry, "функции #{signature(entry.fun)} нет", 1)
      end
    end)
  end

  defp orphan_issues(file, orphan_host, entries, params, check) do
    if file.filename == orphan_host do
      entries
      |> Enum.filter(&is_nil(&1.target))
      |> Enum.map(&orphan_issue(file, params, check, &1))
    else
      []
    end
  end

  defp orphan_issue(file, params, check, %{error: :format} = entry),
    do: stale_issue(file, params, check, entry, "запись не в формате \"path:fun/arity\"", 1)

  defp orphan_issue(file, params, check, entry),
    do: stale_issue(file, params, check, entry, "файла #{entry.path} нет", 1)

  defp stale_issue(file, params, check, entry, reason, line_no) do
    check.format_issue(IssueMeta.for(file, params),
      message: "устаревшая запись ignore #{entry.label}: #{reason}",
      trigger: Issue.no_trigger(),
      line_no: line_no
    )
  end

  defp ignore_entries(params, check, source_files) do
    params
    |> Params.get(:ignore, check)
    |> List.wrap()
    |> Enum.map(fn raw -> target(entry(raw), source_files) end)
  end

  defp entry(raw) when is_binary(raw) do
    label = inspect(raw)

    case Regex.run(@entry, raw, capture: :all_but_first) do
      [path, fun, arity] -> %{label: label, path: path, fun: {fun, String.to_integer(arity)}}
      nil -> %{label: label, error: :format}
    end
  end

  defp entry(raw), do: %{label: inspect(raw), error: :format}

  defp target(%{error: :format} = entry, _source_files), do: Map.put(entry, :target, nil)

  defp target(entry, source_files) do
    matches =
      case Enum.filter(source_files, &(&1.filename == entry.path)) do
        [] -> Enum.filter(source_files, &suffix?(&1.filename, entry.path))
        exact -> exact
      end

    target =
      matches
      |> Enum.map(& &1.filename)
      |> Enum.min(fn -> nil end)

    Map.put(entry, :target, target)
  end

  defp suffix?(filename, path), do: String.ends_with?(filename, "/" <> path)

  defp signature({fun, arity}), do: "#{fun}/#{arity}"
end

# Общие части проверок определений: имя с арностью из головы `def` и замечание из меты нарушения.
defmodule CredoChecks.Def do
  @moduledoc false

  @spec fun(Macro.t()) :: {atom(), non_neg_integer()}

  def fun({:when, _meta, [head, _guards]}), do: fun(head)
  def fun({name, _meta, args}) when is_list(args), do: {name, length(args)}
  def fun({name, _meta, _context}), do: {name, 0}

  @spec issue(map(), keyword()) :: Credo.Issue.t()

  def issue(ctx, meta) do
    Credo.Check.format_issue(
      ctx,
      [
        message: meta[:message],
        trigger: meta[:trigger],
        line_no: meta[:line],
        column: meta[:column]
      ],
      ctx.check
    )
  end
end

defmodule CredoChecks.OptsSchema.Attrs do
  @moduledoc false

  alias CredoChecks.Def

  @defs ~w(def defp defmacro defmacrop)a

  @spec schemas(Macro.t()) :: MapSet.t({atom(), non_neg_integer()})

  def schemas(body) do
    {_ast, {_pending?, schemas}} =
      Macro.prewalk(body, {false, MapSet.new()}, fn
        {:quote, _meta, _args}, state ->
          {nil, state}

        {:@, _meta, [{:opts_schema, _attr, value}]}, {_pending?, schemas} when not is_nil(value) ->
          {nil, {true, schemas}}

        {kind, _meta, [head | _blocks]}, {pending?, schemas} when kind in @defs ->
          {nil, {false, if(pending?, do: MapSet.put(schemas, Def.fun(head)), else: schemas)}}

        node, state ->
          {node, state}
      end)

    schemas
  end
end

defmodule CredoChecks.OptsSchema do
  @moduledoc false

  alias CredoChecks.Def

  use Credo.Check,
    run_on_all: true,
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
      params: [
        parsers: "Модули разбора опций как данных: опции `use` и объявления, не опции вызова.",
        ignore: """
        Существующие нарушения, которые проверка не сообщает: строки `"path:fun/arity"`. Путь —
        конец пути файла (`lib/…`, `fixtures/consumer/lib/…`) и сверяется с путём от корня конфига:
        запись, подходящая нескольким файлам, разрешается более длинным путём. Запись без
        нарушения — отказ проверки; запись без целевого файла сообщается один раз, в первом по
        имени файле.
        """
      ]
    ],
    param_defaults: [
      parsers: ~w(Core.Helper.Opts Core.Prim.Opts Core.Prim.Wrapper Core.Codec.Plugin.Opts Core.Es.Store.Opts
           Core.Es.Aggregate.Repo.Pg.Snapshot),
      ignore: []
    ]

  @reads ~w(get get_lazy fetch fetch! validate validate! has_key?)a
  @transparent ~w(__block__ case cond if unless with fn try receive when and or not ! && || == != === !== ++ -- in)a
  @blocks ~w(do else after rescue catch)a

  @impl true
  def run_on_all_source_files(exec, source_files, params) do
    CredoChecks.Ignore.run(exec, source_files, params,
      check: __MODULE__,
      analysis: &analysis/2,
      issue: &Def.issue/2
    )
  end

  # ---

  defp analysis(source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__, %{check: __MODULE__})
    parsers = Params.get(params, :parsers, __MODULE__)

    {violations, functions} =
      source_file
      |> SourceFile.ast()
      |> modules([])
      |> Enum.reduce({[], %{}}, fn {name, body}, {violations, functions} ->
        {body_violations, body_functions} = module_issues(body)
        violations = if name in parsers, do: violations, else: body_violations ++ violations
        {violations, Map.merge(functions, body_functions)}
      end)

    %{
      ctx: ctx,
      violations: Enum.sort_by(violations, fn {_fun, meta} -> {meta[:line], meta[:column]} end),
      functions: functions
    }
  end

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

  defp module_issues(body) do
    state = %{
      exempt?: false,
      exempt: CredoChecks.OptsSchema.Attrs.schemas(body),
      helpers: helpers(body),
      functions: %{},
      violations: []
    }

    {_ast, state} = Macro.prewalk(body, state, &form/2)
    {state.violations, state.functions}
  end

  # Приватные функции модуля: опции, отданные им, остаются в модуле, и их чтение — чтение
  # вызывающего.
  defp helpers(body) do
    {_ast, helpers} =
      Macro.prewalk(body, %{}, fn
        {:quote, _meta, _args}, helpers ->
          {nil, helpers}

        {:defp, _meta, [head, blocks]}, helpers when is_list(blocks) ->
          {nil, Map.update(helpers, Def.fun(head), [{args(head), blocks}], &(&1 ++ [{args(head), blocks}]))}

        node, helpers ->
          {node, helpers}
      end)

    helpers
  end

  # Схема и `@impl` относятся к функции (имя и арность), а не к клаузе: стоят над первой. `def` внутри
  # `quote` — генерируемый код, схема в нём MUST NOT.
  defp form({:quote, _meta, _args}, state), do: {nil, state}
  defp form({:@, _meta, [{:impl, _attr, [false]}]} = node, state), do: {node, state}
  defp form({:@, _meta, [{:impl, _attr, [_value]}]}, state), do: {nil, %{state | exempt?: true}}

  defp form({kind, _meta, [head | blocks]}, state) when kind in ~w(def defp defmacro defmacrop)a do
    fun = Def.fun(head)
    exempt = if state.exempt?, do: MapSet.put(state.exempt, fun), else: state.exempt

    state = %{
      state
      | exempt?: false,
        exempt: exempt,
        functions: Map.put_new(state.functions, name_arity(head), head_meta(head))
    }

    case blocks do
      [blocks] when kind == :def and is_list(blocks) ->
        if MapSet.member?(exempt, fun) do
          {nil, state}
        else
          violations = Enum.map(clause_issues(head, blocks, state.helpers), &{name_arity(head), issue_meta(&1)})
          {nil, %{state | violations: violations ++ state.violations}}
        end

      _private_or_head ->
        {nil, state}
    end
  end

  defp form(node, state), do: {node, state}

  defp issue_meta(meta) do
    [
      line: meta[:line],
      column: meta[:column],
      trigger: "opts",
      message: "opts читается мимо схемы — @opts_schema над def (use Core.Options) либо опции насквозь"
    ]
  end

  defp name_arity(head) do
    {name, arity} = Def.fun(head)
    {Atom.to_string(name), arity}
  end

  defp head_meta({:when, _meta, [head, _guards]}), do: head_meta(head)
  defp head_meta({_name, meta, _context}), do: meta
  defp head_meta(_head), do: []

  defp args({:when, _meta, [head, _guards]}), do: args(head)
  defp args({_name, _meta, args}) when is_list(args), do: Enum.map(args, &param/1)
  defp args(_head), do: []

  defp param({:\\, _meta, [param, _default]}), do: param(param)
  defp param({name, _meta, context}) when is_atom(name) and is_atom(context), do: name
  defp param(_pattern), do: nil

  # Функция, отдающая `opts` целиком дальше (аргументом вызова, в данных результата), опции не
  # читает: ключи проверяет получатель. `Keyword.validate!` — проверка своих ключей и при передаче.
  defp clause_issues(head, blocks, helpers) do
    if :opts in args(head) do
      env = %{var: :opts, consumer?: false, helpers: helpers, seen: MapSet.new(), site: nil}
      uses = walk_each(Keyword.values(blocks), env, %{reads: [], passed?: false})

      uses.reads
      |> Enum.reverse()
      |> Enum.filter(fn {_meta, fun} -> not uses.passed? or fun in ~w(validate validate!)a end)
      |> Enum.take(1)
      |> Enum.map(fn {meta, _fun} -> meta end)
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
end

defmodule CredoChecks.StartLinkOpts do
  @moduledoc false

  alias CredoChecks.Def

  use Credo.Check,
    run_on_all: true,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      Опции старта OTP-процесса объявляются схемой `@opts_schema` над `start_link/1` в модуле
      с `use Core.Options`: опечатка в ключе — `ArgumentError` в процессе вызывающего, до
      порождения процесса (`docs/rules/17-otp-concurrency.md`, «`init/1`»). Проверка срабатывает
      на `def start_link(opts)`, в том числе с `opts \\ []`, с переменной `opts` в голове и без схемы.

      Не срабатывает на `defdelegate`, на пасс-тру `Supervisor.start_link(children, opts)`,
      на определения внутри `quote` и на `start_link` с литералом, другим аргументом или другим
      значением по умолчанию.
      """,
      params: [
        ignore: """
        Существующие нарушения, которые проверка не сообщает: строки `"path:fun/arity"`. Путь —
        конец пути файла (`lib/…`, `fixtures/consumer/lib/…`) и сверяется с путём от корня конфига:
        запись, подходящая нескольким файлам, разрешается более длинным путём. Запись без
        нарушения — отказ проверки; запись без целевого файла сообщается один раз, в первом по
        имени файле.
        """
      ]
    ],
    param_defaults: [ignore: []]

  @defs ~w(def defp defmacro defmacrop)a

  @impl true
  def run_on_all_source_files(exec, source_files, params) do
    CredoChecks.Ignore.run(exec, source_files, params,
      check: __MODULE__,
      analysis: &analysis/2,
      issue: &Def.issue/2
    )
  end

  # ---

  defp analysis(source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__, %{check: __MODULE__})

    {violations, functions} =
      source_file
      |> SourceFile.ast()
      |> modules()
      |> Enum.reduce({[], %{}}, fn body, {violations, functions} ->
        {body_violations, body_functions} = module_issues(body)
        {body_violations ++ violations, Map.merge(functions, body_functions)}
      end)

    %{
      ctx: ctx,
      violations: Enum.sort_by(violations, fn {_fun, meta} -> {meta[:line], meta[:column]} end),
      functions: functions
    }
  end

  # Модули файла по отдельности: схема одного модуля не относится к `start_link` соседнего.
  defp modules(ast) do
    {_ast, bodies} =
      Macro.prewalk(ast, [], fn
        {:quote, _meta, _args}, bodies ->
          {nil, bodies}

        {:defmodule, _meta, [_name, [do: body]]}, bodies ->
          {nil, [own_body(body) | modules(body)] ++ bodies}

        node, bodies ->
          {node, bodies}
      end)

    bodies
  end

  defp own_body(body) do
    Macro.prewalk(body, fn
      {:defmodule, _meta, _args} -> nil
      node -> node
    end)
  end

  defp module_issues(body) do
    state = %{
      schemas: CredoChecks.OptsSchema.Attrs.schemas(body),
      functions: %{},
      violations: []
    }

    {_ast, state} = Macro.prewalk(body, state, &form/2)
    {state.violations, state.functions}
  end

  defp form({:quote, _meta, _args}, state), do: {nil, state}

  defp form({kind, _meta, [head | blocks]}, state) when kind in @defs do
    fun = Def.fun(head)
    state = %{state | functions: Map.put_new(state.functions, name_arity(fun), head_meta(head))}

    if start_link?(kind, head, blocks) and not MapSet.member?(state.schemas, fun) and
         not pass_through?(blocks) do
      meta = issue_meta(head_meta(head))
      {nil, %{state | violations: [{name_arity(fun), meta} | state.violations]}}
    else
      {nil, state}
    end
  end

  defp form(node, state), do: {node, state}

  defp issue_meta(meta) do
    [
      line: meta[:line],
      column: meta[:column],
      trigger: "start_link",
      message: "start_link/1 принимает опции процесса без схемы — @opts_schema над def (use Core.Options)"
    ]
  end

  defp start_link?(:def, head, [blocks]) when is_list(blocks), do: opts_arg?(head)
  defp start_link?(_kind, _head, _blocks), do: false

  defp opts_arg?({:when, _meta, [head, _guards]}), do: opts_arg?(head)

  defp opts_arg?({:start_link, _meta, [{:\\, _default_meta, [{:opts, _var_meta, context}, []]}]})
       when is_atom(context),
       do: true

  defp opts_arg?({:start_link, _meta, [{:opts, _var_meta, context}]}) when is_atom(context), do: true
  defp opts_arg?(_head), do: false

  # `Supervisor.start_link(children, opts)` — опции чужие: их ключи принадлежат супервизору.
  defp pass_through?([blocks]) do
    {_ast, found?} =
      Macro.prewalk(blocks, false, fn
        {:quote, _meta, _args}, found? -> {nil, found?}
        node, found? -> {node, found? or supervisor_opts?(node)}
      end)

    found?
  end

  defp pass_through?(_blocks), do: false

  defp supervisor_opts?({{:., _dot, [{:__aliases__, _alias, [:Supervisor]}, :start_link]}, _meta, args}),
    do: match?([_children, {:opts, _var_meta, context}] when is_atom(context), args)

  defp supervisor_opts?(_node), do: false

  defp name_arity({name, arity}), do: {Atom.to_string(name), arity}

  defp head_meta({:when, _meta, [head, _guards]}), do: head_meta(head)
  defp head_meta({_name, meta, _context}), do: meta
  defp head_meta(_head), do: []
end

defmodule CredoChecks.OptsDisable do
  @moduledoc false

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: """
      Подавление `CredoChecks.OptsSchema`, `CredoChecks.UseOpts` и `CredoChecks.StartLinkOpts`
      комментарием `# credo:disable-for-next-line`, `-for-lines:N`, `-for-this-file` или
      `-for-previous-line` запрещено: комментарий обходит ратчет и не виден в конфиге, законный
      способ — `ignore:` (`docs/rules/app/20-agreements.md`, «Схема опций и ратчет»). Строки
      внутри литералов комментариями не считаются.
      """
    ]

  @checks ~w(CredoChecks.OptsSchema CredoChecks.UseOpts CredoChecks.StartLinkOpts)
  @directive ~r/\A#\s*credo:disable-for-(?:next-line|lines:\d+|this-file|previous-line)\b/

  @impl true
  def run(%SourceFile{} = source_file, params) do
    ctx = Context.build(source_file, params, __MODULE__)

    source_file
    |> SourceFile.source()
    |> comments()
    |> Enum.filter(&suppression?/1)
    |> Enum.map(&issue(ctx, &1))
  end

  # ---

  defp comments(source) do
    {_ast, comments} = Code.string_to_quoted_with_comments!(source, columns: true)
    comments
  end

  defp suppression?(%{text: text}) do
    Regex.match?(@directive, text) and Enum.any?(@checks, &String.contains?(text, &1))
  end

  defp issue(ctx, comment) do
    format_issue(ctx,
      message: "подавление проверки опций комментарием запрещено — используйте ignore:",
      trigger: "# credo:disable",
      line_no: comment.line,
      column: comment.column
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
