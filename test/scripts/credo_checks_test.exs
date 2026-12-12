Code.require_file("../../scripts/credo_checks.exs", __DIR__)

defmodule CredoChecks.FunctionExportedTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.FunctionExported

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "function_exported?/3 — нарушение с заменой" do
    """
    defmodule A do
      def codec?(mod), do: function_exported?(mod, :__es_type__, 0)
    end
    """
    |> to_source_file()
    |> run_check(FunctionExported)
    |> assert_issue(fn issue ->
      assert issue.line_no == 2
      assert issue.trigger == "function_exported?"
      assert issue.message =~ "Core.Helper.Module.exports?/3"
    end)
  end

  test "Kernel.function_exported?/3 и :erlang.function_exported/3 — нарушения" do
    """
    defmodule A do
      def a?(mod), do: Kernel.function_exported?(mod, :a, 0)
      def b?(mod), do: :erlang.function_exported(mod, :b, 0)
    end
    """
    |> to_source_file()
    |> run_check(FunctionExported)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) |> Enum.sort() == [2, 3] end)
  end

  test "захват &function_exported?/3 — нарушение" do
    """
    defmodule A do
      def codecs(mods), do: Enum.filter(mods, &function_exported?(&1, :__es_type__, 0))
    end
    """
    |> to_source_file()
    |> run_check(FunctionExported)
    |> assert_issue()
  end

  test "защищённый Code.ensure_loaded? вызов тоже нарушение: замена одна" do
    """
    defmodule A do
      def a?(mod), do: Code.ensure_loaded?(mod) and function_exported?(mod, :a, 0)
    end
    """
    |> to_source_file()
    |> run_check(FunctionExported)
    |> assert_issue()
  end

  test "хелпер и одноимённая функция другого модуля — без нарушений" do
    """
    defmodule A do
      alias Core.Helper

      def a?(mod), do: Helper.Module.exports?(mod, :a, 0)
      def b?(mod), do: Other.function_exported?(mod, :b, 0)
    end
    """
    |> to_source_file()
    |> run_check(FunctionExported)
    |> refute_issues()
  end
end

defmodule CredoChecks.UseOptsTest do
  use Credo.Test.Case,
    async: true

  alias Credo.Check.ConfigComment
  alias Credo.Check.ConfigCommentFinder
  alias CredoChecks.UseOpts

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "bind_quoted в defp модуля с __using__ — нарушение" do
    """
    defmodule B do
      defmacro __using__(_opts), do: body([])

      defp body(opts) do
        quote bind_quoted: [opts: opts] do
          @opts opts
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> assert_issue(fn issue ->
      assert issue.line_no == 5
      assert issue.message =~ "bind_quoted"
    end)
  end

  test "bind_quoted в модуле без __using__ — без нарушений" do
    """
    defmodule M do
      defmacro build(opts) do
        quote bind_quoted: [opts: opts], do: @opts(opts)
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> refute_issues()
  end

  test "пролог мимо expand! — нарушение на первом употреблении opts" do
    """
    defmodule B do
      alias Core.Helper

      defmacro __using__(opts) do
        Helper.Opts.validate!(opts, [], [], "B")
        quote(do: :ok)
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> assert_issue(fn issue ->
      assert issue.line_no == 5
      assert issue.message =~ "Core.Helper.Opts.expand!/3"
    end)
  end

  test "пролог через expand! или Prim.Opts.prepare! — без нарушений" do
    """
    defmodule A do
      alias Core.Helper

      defmacro __using__(opts) do
        opts = Helper.Opts.expand!(opts, __CALLER__, "A")
        Helper.Opts.validate!(opts, [], [], "A")
        quote(do: unquote(opts))
      end
    end

    defmodule B do
      defmacro __using__(opts) do
        opts |> Core.Helper.Opts.expand!(__CALLER__, "B") |> body()
      end
    end

    defmodule C do
      alias Core.Prim

      defmacro __using__(opts), do: Prim.Opts.prepare!(opts, C)
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> refute_issues()
  end

  test "opts со значением по умолчанию проверяется как opts" do
    """
    defmodule B do
      defmacro __using__(opts \\\\ []) do
        quote(do: unquote(opts))
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> assert_issue(fn issue -> assert issue.line_no == 3 end)
  end

  test "guard __using__ над opts — употребление до пролога" do
    """
    defmodule B do
      defmacro __using__(opts) when is_list(opts) do
        opts |> Core.Helper.Opts.expand!(__CALLER__, "B") |> body()
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> assert_issue(fn issue -> assert issue.line_no == 2 end)
  end

  test "_opts — без нарушений" do
    """
    defmodule B do
      defmacro __using__(_opts), do: quote(do: :ok)
    end
    """
    |> to_source_file()
    |> run_check(UseOpts)
    |> refute_issues()
  end

  test "функции ключей — нарушение вне Prim.Wrapper" do
    source = """
    defmodule B do
      def required_keys, do: []
      def optional_keys(), do: []
      def expression_keys, do: []
    end
    """

    source
    |> to_source_file()
    |> run_check(UseOpts)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) |> Enum.sort() == [2, 3, 4] end)

    source
    |> to_source_file("lib/core/prim/wrapper.ex")
    |> run_check(UseOpts)
    |> refute_issues()
  end

  test "credo:disable-for-next-line снимает нарушение пролога" do
    source_file =
      to_source_file("""
      defmodule B do
        defmacro __using__(opts) do
          # credo:disable-for-next-line CredoChecks.UseOpts
          Helper.Opts.require!(opts, [:a], "B")
          quote(do: use(Other, unquote(opts)))
        end
      end
      """)

    {_file, comments} = ConfigCommentFinder.find_and_set_in_source_file(source_file)

    issues =
      source_file
      |> run_check(UseOpts)
      |> assert_issue()
      |> List.wrap()

    assert Enum.reject(issues, fn issue -> Enum.any?(comments, &ConfigComment.ignores_issue?(&1, issue)) end) == []
  end
end

defmodule CredoChecks.OptsSchemaTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.OptsSchema

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "Keyword.get(opts, …) в публичной функции без схемы — нарушение" do
    """
    defmodule A do
      def run(source, opts \\\\ []) do
        size = Keyword.get(opts, :batch_size, 100)
        {source, size}
      end
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.trigger == "opts"
      assert issue.message =~ "@opts_schema"
    end)
  end

  test "схема над первой клаузой снимает нарушение со всех клауз функции, но не с соседней" do
    """
    defmodule A do
      use Core.Options

      @opts_schema [size: [type: :pos_integer, default: 1, doc: "Размер."]]
      @spec run(term(), keyword()) :: term()

      def run(source, opts \\\\ [])
      def run(nil, opts), do: Keyword.fetch!(opts, :size)
      def run(source, opts), do: {source, Keyword.fetch!(opts, :size)}

      def other(opts), do: Keyword.fetch!(opts, :size)
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issue(fn issue -> assert issue.line_no == 11 end)
  end

  test "opts[:…], Keyword.fetch/2 и Keyword.validate!/2 — нарушения" do
    """
    defmodule A do
      def a(opts), do: opts[:size]
      def b(opts), do: Keyword.fetch(opts, :size)
      def c(opts), do: Keyword.validate!(opts, size: 1)
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [2, 3, 4] end)
  end

  test "обратный вызов с @impl, defp и defmacro — без нарушений" do
    """
    defmodule A do
      @behaviour Plug

      @impl true
      def init(opts), do: Keyword.get(opts, :path)

      @impl Plug
      def call(conn, opts), do: {conn, opts[:path]}

      defp size(opts), do: Keyword.fetch!(opts, :size)
      defmacro build(opts), do: Keyword.get(opts, :name)
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> refute_issues()
  end

  test "@impl false обратного вызова не делает — нарушение" do
    """
    defmodule A do
      @impl false
      def init(opts), do: Keyword.get(opts, :path)
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issue(fn issue -> assert issue.line_no == 3 end)
  end

  test "опции целиком уходят дальше — вызовом, в спецификации ребёнка, после правки — без нарушений" do
    """
    defmodule A do
      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name))

      def child_spec(opts) do
        %{id: Keyword.get(opts, :name) || __MODULE__, start: {__MODULE__, :start_link, [opts]}}
      end

      def run(source, opts) do
        if Keyword.get(opts, :dry?), do: :ok, else: opts |> Keyword.delete(:dry?) |> Other.run(source)
      end
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> refute_issues()
  end

  test "правка опций без передачи дальше и Keyword.validate! при передаче — нарушения" do
    """
    defmodule A do
      def run(opts) do
        merged = Keyword.merge([size: 1], opts)
        {merged, Keyword.get(opts, :size)}
      end

      def other(opts) do
        opts = Keyword.validate!(opts, size: 1)
        Other.run(opts)
      end
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [4, 8] end)
  end

  test "def внутри quote — генерируемый код, схема там MUST NOT — без нарушений" do
    """
    defmodule A do
      def build(name, opts) do
        quote do
          def unquote(name)(opts), do: Keyword.get(opts, :size)
          @opts unquote(opts)
        end
      end

      quote do
        def run(opts), do: opts[:size]
      end
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> refute_issues()
  end

  test "опции в приватный хелпер модуля не уходят дальше: его чтение — чтение функции" do
    """
    defmodule A do
      def run(source, opts), do: {source, size(opts)}
      def other(opts), do: Other.run(limit(opts))

      defp size(options), do: options |> Keyword.get(:size) |> bounded(options)
      defp bounded(size, options), do: min(size, Keyword.fetch!(options, :max))
      defp limit(opts), do: opts
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issue(fn issue -> assert {issue.line_no, issue.column} == {2, 44} end)
  end

  test "модуль разбора опций как данных — без нарушений, его соседи и вложенные — проверяются" do
    """
    defmodule Core.Prim.Opts do
      def boolean!(opts, keys), do: Enum.map(keys, &Keyword.get(opts, &1))

      defmodule Inner do
        def run(opts), do: opts[:size]
      end
    end

    defmodule Core.Codec.Plugin do
      defmodule Opts do
        def fields!(opts), do: Keyword.fetch!(opts, :fields)
      end

      def run(opts), do: opts[:size]
    end
    """
    |> to_source_file()
    |> run_check(OptsSchema)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [5, 14] end)
  end
end

defmodule CredoChecks.UseOptsPerLineTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.UseOptsPerLine

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "две опции в строке use — нарушение" do
    """
    defmodule A do
      use Core.Enum, name: "Статус", values: ~w(new done)a
    end
    """
    |> to_source_file()
    |> run_check(UseOptsPerLine)
    |> assert_issue(fn issue ->
      assert issue.line_no == 2
      assert issue.trigger == "use"
      assert issue.message =~ "отдельной строке"
    end)
  end

  test "опции на строках после use, но две в одной строке или первая в строке use — нарушения" do
    """
    defmodule A do
      use Core.Enum,
        name: "Статус", values: ~w(new done)a

      use Core.Struct, name: "Заказ",
        fields: [id: [type: :integer], total: [type: :integer]]

      use Core.Codec, [name: "Кодек", plugins: []]
    end
    """
    |> to_source_file()
    |> run_check(UseOptsPerLine)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [2, 5, 8] end)
  end

  test "единственная опция в строке use — нарушение" do
    """
    defmodule A do
      use ExUnit.Case, async: true
      use Core.Struct, fields: [id: [type: :integer]]
      use Core.Codec, [name: "Кодек"]
    end
    """
    |> to_source_file()
    |> run_check(UseOptsPerLine)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [2, 3, 4] end)
  end

  test "опция-выражение в строке use — нарушение" do
    """
    defmodule A do
      def f(builder, opts) do
        quote do
          use Core.Es.Cmd, @opts
          use Core.Repo, Keyword.new()
          use unquote(builder), unquote(opts)
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOptsPerLine)
    |> assert_issues(fn issues -> assert Enum.map(issues, & &1.line_no) == [4, 5, 6] end)
  end

  test "единственная опция не в строке use, опции построчно и use без опций — без нарушений" do
    """
    defmodule A do
      use GenServer
      use ExUnit.Case,
        async: true
      use Core.Struct,
        fields: [id: [type: :integer], total: [type: :integer]]

      def f(builder, opts) do
        use Core.Es.Cmd,
          @opts
        use unquote(builder),
          unquote(opts)
      end

      use Core.Enum,
        name: "Статус",
        values: ~w(new done)a

      quote do
        use Core.Codec,
          name: unquote(name),
          plugins: []
      end
    end
    """
    |> to_source_file()
    |> run_check(UseOptsPerLine)
    |> refute_issues()
  end
end

defmodule CredoChecks.ConstantMapPerLineTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.ConstantMapPerLine

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "две пары карты-константы в строке — нарушение" do
    """
    defmodule A do
      @tag_by_mod %{Event.Placed => "order.placed", Event.ItemChanged => "order.item_changed"}
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> assert_issue(fn issue ->
      assert issue.line_no == 2
      assert issue.trigger == "%{"
      assert issue.message =~ "каждая пара"
      assert issue.message =~ "docs/rules/20-agreements.md"
    end)
  end

  test "пары на разных строках, но две на одной — нарушение" do
    """
    defmodule A do
      @config %{
        a: 1, b: 2,
        c: 3
      }
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> assert_issue(fn issue -> assert issue.line_no == 2 end)
  end

  test "одна пара и пустая карта — без нарушений" do
    """
    defmodule A do
      @tag %{Event.Placed => "order.placed"}
      @empty %{}
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "многострочная карта по паре на строке — без нарушений" do
    """
    defmodule A do
      @tag_by_mod %{
        Event.Placed => "order.placed",
        Event.ItemChanged => "order.item_changed"
      }
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "вложенная карта в значении пары — вне области" do
    """
    defmodule A do
      @config %{
        nested: %{a: 1, b: 2},
        other: 3
      }
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "типы, спецификации и обратные вызовы — вне области" do
    """
    defmodule A do
      @type config :: %{a: 1, b: 2}
      @typep configp :: %{a: 1, b: 2}
      @opaque configo :: %{a: 1, b: 2}
      @spec run(%{a: 1, b: 2}) :: :ok
      @callback run(%{a: 1, b: 2}) :: :ok

      def run(_config), do: :ok
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "структура, pattern-карта, карта в списке и keyword-списке — вне области" do
    """
    defmodule A do
      @opts %Options{a: 1, b: 2}
      @all [%{a: 1, b: 2}, %{c: 3, d: 4}]
      @keyword [one: %{a: 1, b: 2}, two: %{c: 3, d: 4}]

      def pick(%{a: a, b: b}), do: {a, b}

      def match(map) do
        case map do
          %{c: c, d: d} -> {c, d}
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "карта в for — вне области" do
    """
    defmodule A do
      @all for name <- ~w(a b)a, into: %{}, do: {name, %{a: 1, b: 2}}
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test "карта-update — не литерал, вне области" do
    """
    defmodule A do
      @base %{
        a: 0,
        b: 0
      }

      @config %{@base | a: 1, b: 2}
    end
    """
    |> to_source_file()
    |> run_check(ConstantMapPerLine)
    |> refute_issues()
  end

  test ".credo.exs: default — lib, test, scripts; consumer — все файлы фикстуры" do
    {config, _binding} = Code.eval_file(Path.expand("../../.credo.exs", __DIR__))

    default = Enum.find(config.configs, &(&1.name == "default"))
    consumer = Enum.find(config.configs, &(&1.name == "consumer"))

    assert {ConstantMapPerLine, [files: %{included: ["lib/", "test/", "scripts/"]}]} in default.checks.enabled
    assert {ConstantMapPerLine, []} in consumer.checks.enabled
  end
end

defmodule CredoChecks.EnumValuesTableTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.EnumValuesTable

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "значение без строки таблицы — нарушение с перечнем значений" do
    ~S'''
    defmodule Status do
      @moduledoc """
      Статус

      | Значение | Описание |
      |---|---|
      | `:new` | создан |
      """

      use Core.Enum,
        name: first_line(@moduledoc),
        values: ~w(new done failed)a
    end
    '''
    |> to_source_file()
    |> run_check(EnumValuesTable)
    |> assert_issue(fn issue ->
      assert issue.line_no == 10
      assert issue.message =~ "`:done`, `:failed`"
    end)
  end

  test "без таблицы, @moduledoc false, ячейка не в форме inspect и codes: — нарушения" do
    ~S'''
    defmodule NoTable do
      @moduledoc "Статус"

      use Core.Enum,
        name: "Статус",
        values: [:new]
    end

    defmodule Hidden do
      @moduledoc false

      use Core.Enum,
        name: "Статус",
        values: ~w(new)a
    end

    defmodule BareCell do
      @moduledoc """
      Статус

      | Значение | Описание |
      |---|---|
      | new | создан |
      """

      use Core.Enum,
        name: "Статус",
        values: ~w(new)a
    end

    defmodule Kind do
      @moduledoc """
      Вид

      | Значение | Код | Описание |
      |---|---|---|
      | `:human` | 1 | человек |
      """

      use Core.Enum,
        name: "Вид",
        codes: %{human: 1, car: 2}
    end
    '''
    |> to_source_file()
    |> run_check(EnumValuesTable)
    |> assert_issues(fn issues ->
      assert Enum.map(issues, &{&1.line_no, &1.message =~ "`:new`" or &1.message =~ "`:car`"}) ==
               [{4, true}, {12, true}, {26, true}, {40, true}]
    end)
  end

  test "каждое значение в таблице, значения не литералом и use другого модуля — без нарушений" do
    ~S'''
    defmodule Status do
      @moduledoc """
      Статус

      Описание выше таблицы.

      | Значение | Описание |
      |---|---|
      | `:new` | создан |
      | `:done` | выполнен |
      """

      use Core.Enum,
        name: first_line(@moduledoc),
        values: ~w(new done)a

      defmodule Nested do
        @moduledoc "Вложенный модуль без enum"
      end
    end

    defmodule Derived do
      @moduledoc "Статус"

      use Core.Enum,
        name: "Статус",
        values: @values
    end

    defmodule Other do
      @moduledoc "Не enum"

      use Core.Struct,
        name: "Структура",
        values: ~w(a b)a
    end
    '''
    |> to_source_file()
    |> run_check(EnumValuesTable)
    |> refute_issues()
  end
end

defmodule CredoChecks.ShortDoTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.ShortDo

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "короткая форма в строке шапки — нарушение" do
    """
    defmodule A do
      def run(x) do
        if x, do: :ok
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.trigger == "if"
      assert issue.message =~ "со своей строки"
      assert issue.message =~ "docs/rules/20-agreements.md"
    end)
  end

  test "тело перенесено под do: — нарушение" do
    """
    defmodule A do
      def run(x) do
        if x,
          do:
            :ok
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "тело — на строке ключа"
    end)
  end

  test "многострочное else: в скобках при коротком do: — нарушение" do
    """
    defmodule A do
      def run(id) do
        with {:ok, user} <- fetch(id),
          do: user,
          else: (error ->
            log(error)
            error
          )
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "else: тело — одной строкой"
    end)
  end

  test "блочная форма с коротким else-клаузом — нарушение: блоки сворачиваются вместе" do
    """
    defmodule A do
      def run(id) do
        with {:ok, user} <- fetch(id) do
          user
        else
          _ -> :error
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "свернуть"
    end)
  end

  test "мультиблок: тела сворачиваются не все — без нарушений" do
    """
    defmodule A do
      def run(id) do
        with {:ok, user} <- fetch(id) do
          user
        else
          error ->
            log(error)
            error
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end

  test "короткая форма не помещается в строку — нарушение" do
    body = String.duplicate("a", 120)

    """
    defmodule A do
      def run(x) do
        if x,
          do: #{body}
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "не помещается"
    end)
  end

  test "короткая форма ровно в line_length — без нарушений" do
    body = String.duplicate("a", 110)

    """
    defmodule A do
      def run(x) do
        if x,
          do: #{body}
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end

  test "два блока на одной строке — нарушение" do
    """
    defmodule A do
      def run(x) do
        if x,
          do: :ok, else: :error
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "каждый блок со своей строки"
    end)
  end

  test "with с многострочной шапкой, do: и else: на своих строках — без нарушений" do
    """
    defmodule A do
      def run(id) do
        with {:ok, user} <- fetch(id),
             {:ok, account} <- fetch_account(user),
             do: account,
             else: (error -> error)
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end

  test "блочная форма, которая помещается в `do:`-форму, — нарушение" do
    """
    defmodule A do
      def run(job) do
        if ready? do
          process(job)
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 3
      assert issue.message =~ "свернуть"
    end)
  end

  test "блочная форма с телом длиннее line_length — без нарушений" do
    """
    defmodule A do
      def run(job) do
        if ready? do
          process(job, "тело не помещается в строку do: и остаётся блочным — ровно поэтому блок и не сворачивается никогда")
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end

  test "line_length — параметр: длинная для блока строка не помещается при меньшем пределе" do
    source = """
    defmodule A do
      def run(job) do
        if ready? do
          process(job, :option_one, :option_two)
        end
      end
    end
    """

    source
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue()

    source
    |> to_source_file()
    |> run_check(ShortDo, line_length: 40)
    |> refute_issues()
  end

  test "do: внутри def …, do: if(...) — нарушение" do
    """
    defmodule A do
      def run(x), do: if(x, do: :ok)
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 2
      assert issue.trigger == "if"
    end)
  end

  test "комментарий внутри блока — свёртка запрещена, без нарушений" do
    """
    defmodule A do
      def run(job) do
        if ready? do
          # комментарий потеряется при свёртке
          process(job)
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end

  test "unless с коротким телом на строке шапки — нарушение; блочный — без нарушений" do
    """
    defmodule A do
      def run(x), do: unless(x, do: :error)

      def other(x) do
        unless x do
          # ошибка ожидаема
          raise "нет"
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> assert_issue(fn issue ->
      assert issue.line_no == 2
      assert issue.trigger == "unless"
    end)
  end

  test "захват &if(...) — вне области" do
    """
    defmodule A do
      def run(calls), do: Enum.map(calls, &if(&1, do: :ok))
    end
    """
    |> to_source_file()
    |> run_check(ShortDo)
    |> refute_issues()
  end
end

defmodule CredoChecks.ShortdocTest do
  use Credo.Test.Case,
    async: true

  alias CredoChecks.Shortdoc

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "Mix task без @shortdoc — нарушение со ссылкой на правило и mix help" do
    """
    defmodule Mix.Tasks.Foo do
      use Mix.Task

      @impl true
      def run(_args), do: :ok
    end
    """
    |> to_source_file("lib/mix/tasks/foo.ex")
    |> run_check(Shortdoc)
    |> assert_issue(fn issue ->
      assert issue.line_no == 1
      assert issue.message =~ "mix help"
      assert issue.message =~ "20-agreements.md"
    end)
  end

  test "Mix task с @shortdoc — без нарушений" do
    """
    defmodule Mix.Tasks.Foo do
      @shortdoc "Сделать дело"
      use Mix.Task

      @impl true
      def run(_args), do: :ok
    end
    """
    |> to_source_file("lib/mix/tasks/foo.ex")
    |> run_check(Shortdoc)
    |> refute_issues()
  end

  test "не-Mix-task модуль без @shortdoc — без нарушений" do
    """
    defmodule Core.Foo do
      def run, do: :ok
    end
    """
    |> to_source_file("lib/core/foo.ex")
    |> run_check(Shortdoc)
    |> refute_issues()
  end

  test "модуль в lib/mix/tasks без use Mix.Task и без @shortdoc — без нарушений" do
    """
    defmodule Mix.Tasks.Foo.Helper do
      def run(_args), do: :ok
    end
    """
    |> to_source_file("lib/mix/tasks/foo/helper.ex")
    |> run_check(Shortdoc)
    |> refute_issues()
  end

  test "use Mix.Task без @shortdoc — нарушение" do
    """
    defmodule Mix.Tasks.Foo do
      use Mix.Task, shortdoc: false

      def run(_args), do: :ok
    end
    """
    |> to_source_file("lib/mix/tasks/foo.ex")
    |> run_check(Shortdoc)
    |> assert_issue(fn issue ->
      assert issue.line_no == 1
      assert issue.message =~ "mix help"
    end)
  end
end
