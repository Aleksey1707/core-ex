defmodule Core.DefAnnotationTest do
  use ExUnit.Case, async: true

  alias Core.DefAnnotation.Context

  defmodule Probe do
    @moduledoc false

    def declare(%Context{} = ctx) do
      record(ctx, :declare, %{
        value: ctx.value,
        call: ctx.call,
        function: ctx.function,
        env: ctx.env,
        env_function: ctx.env.function,
        env_module: ctx.env.module,
        options: ctx.options,
        doc: Module.get_attribute(ctx.env.module, :doc)
      })

      case Keyword.get(ctx.options, :fail) do
        :declare_string -> {:error, "declare failed"}
        :declare_exception -> {:error, %ArgumentError{message: "declare exception"}}
        _ -> {:ok, %{value: ctx.value, function: ctx.function, options: ctx.options}}
      end
    end

    def wrap(%Context{} = ctx, state, body) do
      record(ctx, :wrap, %{
        value: ctx.value,
        call: ctx.call,
        function: ctx.function,
        env_function: ctx.env.function,
        options: ctx.options,
        state: state,
        body: body
      })

      case Keyword.get(ctx.options, :fail) do
        :wrap_string ->
          {:error, "wrap failed"}

        :wrap_not_ast ->
          {:ok, {:not, :valid, :ast}}

        _ ->
          {:ok,
           quote do
             {:probe, unquote(ctx.value), unquote(Macro.escape(state)), unquote(body)}
           end}
      end
    end

    def record(%Context{} = ctx, key, payload) do
      id = {ctx.env.module, key}
      :persistent_term.put(id, [payload | :persistent_term.get(id, [])])
      :ok
    end

    defmacro __using__(opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, opts)
    end
  end

  defmodule ProbeA do
    @moduledoc false

    def declare(%Context{} = ctx), do: {:ok, ctx.value}

    def wrap(%Context{} = ctx, state, body) do
      {:ok,
       quote do
         {:a, unquote(ctx.value), unquote(state), unquote(body)}
       end}
    end

    defmacro __using__(_opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, attribute: :a_tag, label: "A")
    end
  end

  defmodule ProbeB do
    @moduledoc false

    def declare(%Context{} = ctx), do: {:ok, ctx.value}

    def wrap(%Context{} = ctx, state, body) do
      {:ok,
       quote do
         {:b, unquote(ctx.value), unquote(state), unquote(body)}
       end}
    end

    defmacro __using__(_opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, attribute: :b_tag, label: "B")
    end
  end

  defmodule NoWrap do
    @moduledoc false

    def declare(%Context{} = ctx), do: {:ok, ctx.value}

    defmacro __using__(_opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, attribute: :no_wrap, label: "NoWrap")
    end
  end

  defmodule ProbeBuilder do
    @moduledoc false

    use Core.DefAnnotationTest.Probe,
      attribute: :probe,
      label: "Probe"

    defmacro __using__(_opts) do
      quote do
        def generated(value), do: {:generated, value}
      end
    end
  end

  defmodule Plain do
    @moduledoc false

    use ProbeBuilder
  end

  describe "обёртка тела" do
    test "каждая клауза обёрнута, declare один раз, plain-функция не обёрнута" do
      module =
        compile("""
        @probe :one
        def f(:a), do: :a
        def f(:b), do: :b

        def plain(value), do: value
        """)

      state = %{value: :one, function: {:f, 1}, options: []}

      assert module.f(:a) == {:probe, :one, state, :a}
      assert module.f(:b) == {:probe, :one, state, :b}
      assert module.plain(1) == 1

      assert [declared] = declares(module)
      assert declared.value == :one
      assert declared.function == {:f, 1}
      assert declared.env_function == {:f, 1}
      assert declared.env_module == module
      assert %Macro.Env{module: ^module} = declared.env
      assert {:f, _, [:a]} = declared.call

      assert [first, second] = wraps(module)
      assert first.state == state
      assert second.state == state
      assert {:f, _, [:a]} = first.call
      assert {:f, _, [:b]} = second.call
    end

    test "ctx.value, ctx.function, ctx.env, ctx.options и @doc верны" do
      module =
        compile(
          """
          @probe :documented
          @doc "Описание f."
          def documented(value), do: value
          """,
          attribute: :probe,
          label: "Probe",
          options: [tag: :custom]
        )

      assert {:probe, :documented, _state, :ok} = module.documented(:ok)

      assert [declared] = declares(module)
      assert declared.value == :documented
      assert declared.function == {:documented, 1}
      assert declared.env_function == {:documented, 1}
      assert %Macro.Env{module: ^module} = declared.env
      assert declared.options == [tag: :custom]
      assert {_line, "Описание f."} = declared.doc

      assert [wrapped] = wraps(module)
      assert wrapped.options == [tag: :custom]
    end

    test "state доходит до wrap на каждой клаузе" do
      module =
        compile("""
        @probe :shared
        def f(1), do: :one
        def f(2), do: :two
        """)

      expected = %{value: :shared, function: {:f, 1}, options: []}

      assert module.f(1) == {:probe, :shared, expected, :one}
      assert module.f(2) == {:probe, :shared, expected, :two}
      assert Enum.map(wraps(module), & &1.state) == [expected, expected]
    end

    test "неявный try остаётся внутри обёртки" do
      module =
        compile("""
        @probe :handled
        def f(value) do
          raise ArgumentError, "boom"
        rescue
          ArgumentError -> {:rescued, value}
        end
        """)

      assert {:probe, :handled, _state, {:rescued, 1}} = module.f(1)

      assert [wrapped] = wraps(module)
      assert {:try, _, _} = wrapped.body
    end
  end

  describe "несколько владельцев" do
    test "первый use — внешний слой" do
      module =
        compile("""
        use Core.DefAnnotationTest.ProbeA
        use Core.DefAnnotationTest.ProbeB

        @a_tag :a
        @b_tag :b
        def f(value), do: value
        """)

      assert module.f(1) == {:a, :a, :a, {:b, :b, :b, 1}}
    end

    test "атрибуты независимы, второй слой работает без первого, plain не обёрнут" do
      module =
        compile("""
        use Core.DefAnnotationTest.ProbeA
        use Core.DefAnnotationTest.ProbeB

        @b_tag :only_b
        def with_b(value), do: value

        def plain(value), do: value
        """)

      assert module.with_b(1) == {:b, :only_b, :only_b, 1}
      assert module.plain(1) == 1
    end
  end

  describe "голова функции" do
    test "голова без тела с умолчаниями объявляет полную арность, клаузы находят state" do
      module =
        compile("""
        @probe :head
        @doc "Описание h."
        def h(value, opts \\\\ [])
        def h(1, opts), do: {:one, opts}
        def h(value, opts), do: {:other, value, opts}
        """)

      state = %{value: :head, function: {:h, 2}, options: []}

      assert module.h(1) == {:probe, :head, state, {:one, []}}
      assert module.h(2) == {:probe, :head, state, {:other, 2, []}}
      assert module.h(1, mode: :fast) == {:probe, :head, state, {:one, [mode: :fast]}}

      assert [declared] = declares(module)
      assert declared.function == {:h, 2}
      assert declared.env_function == nil
      assert {_line, "Описание h."} = declared.doc

      assert [first, second] = wraps(module)
      assert first.function == {:h, 2}
      assert first.state == state
      assert second.state == state
    end

    test "динамическая голова с телом берёт функцию из env маркера" do
      module =
        compile("""
        name = :dynamic
        @probe :dynamic
        def unquote(name)(value), do: {:body, value}
        """)

      state = %{value: :dynamic, function: {:dynamic, 1}, options: []}

      assert module.dynamic(1) == {:probe, :dynamic, state, {:body, 1}}

      assert [declared] = declares(module)
      assert declared.function == {:dynamic, 1}
      assert [%{function: {:dynamic, 1}}] = wraps(module)
    end

    test "def из quote модуля с движком в модуле без install — обычный Kernel.def" do
      assert Plain.generated(1) == {:generated, 1}
    end
  end

  describe "атрибут владельца" do
    test "nil — значение атрибута, а не его отсутствие" do
      module =
        compile("""
        @probe nil
        def f(value), do: value
        """)

      state = %{value: nil, function: {:f, 1}, options: []}

      assert module.f(:ok) == {:probe, nil, state, :ok}

      assert [declared] = declares(module)
      assert declared.value == nil

      assert [wrapped] = wraps(module)
      assert wrapped.value == nil
    end

    test "висячий атрибут nil — CompileError" do
      assert_compile_error(
        ~r/^Probe: @probe: висячий атрибут: за ним нет def$/,
        """
        def f(value), do: value
        @probe nil
        """
      )
    end

    test "не накопительный: разные значения не делят список, plain после аннотированной не обёрнут" do
      module =
        compile("""
        @probe :first
        def first, do: :one

        @probe :second
        def second, do: :two

        def plain, do: :plain
        """)

      assert {:probe, :first, _, :one} = module.first()
      assert {:probe, :second, _, :two} = module.second()
      assert module.plain() == :plain

      assert Enum.map(declares(module), & &1.value) == [:first, :second]
      assert length(wraps(module)) == 2
    end
  end

  describe "отказы владельца" do
    test "declare строкой — CompileError <label>: <fun>: <reason>" do
      assert_compile_error(
        ~r/^Probe: f\/1: declare failed$/,
        "@probe :value\ndef f(value), do: value",
        attribute: :probe,
        label: "Probe",
        options: [fail: :declare_string]
      )
    end

    test "declare исключением — Exception.message/1" do
      assert_compile_error(
        ~r/^Probe: f\/1: declare exception$/,
        "@probe :value\ndef f(value), do: value",
        attribute: :probe,
        label: "Probe",
        options: [fail: :declare_exception]
      )
    end

    test "wrap строкой — CompileError <label>: <fun>: <reason>" do
      assert_compile_error(
        ~r/^Probe: f\/1: wrap failed$/,
        "@probe :value\ndef f(value), do: value",
        attribute: :probe,
        label: "Probe",
        options: [fail: :wrap_string]
      )
    end

    test "не-AST результат wrap — CompileError" do
      assert_compile_error(
        ~r/^Probe: f\/1: wrap\/3 вернул не-AST/,
        "@probe :value\ndef f(value), do: value",
        attribute: :probe,
        label: "Probe",
        options: [fail: :wrap_not_ast]
      )
    end
  end

  describe "отказы объявления" do
    test "атрибут над defp, defmacro, defmacrop — только у def" do
      for kind <- ~w(defp defmacro defmacrop) do
        assert_compile_error(
          ~r/^Probe: f\/1: @probe стоит над #{kind}: аннотация — только у def$/,
          """
          @probe :value
          #{kind} f(value), do: value
          """
        )
      end
    end

    test "атрибут над defdelegate — def раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над def, раскрытым мимо движка \(defdelegate, Kernel\.def, тело не do:\)$/,
        """
        @probe :value
        defdelegate f(value), to: Keyword, as: :keys
        """
      )
    end

    test "атрибут над Kernel.def — def раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над def, раскрытым мимо движка \(defdelegate, Kernel\.def, тело не do:\)$/,
        """
        @probe :value
        Kernel.def f(value), do: value
        """
      )
    end

    test "атрибут над Kernel.def без тела — def раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над def, раскрытым мимо движка \(defdelegate, Kernel\.def, тело не do:\)$/,
        """
        @probe :value
        Kernel.def f(value)
        """
      )
    end

    test "атрибут над def без do: — def раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над def, раскрытым мимо движка \(defdelegate, Kernel\.def, тело не do:\)$/,
        """
        @probe :value
        def f(value), rescue: value
        """
      )
    end

    test "атрибут перед второй клаузой — ставится перед первой клаузой" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe ставится перед первой клаузой функции$/,
        """
        def f(:a), do: :a
        @probe :value
        def f(:b), do: :b
        """
      )
    end

    test "атрибут между головой без тела и клаузой — ставится перед головой функции" do
      assert_compile_error(
        ~r/^Probe: f\/2: @probe ставится перед головой функции$/,
        """
        def f(value, opts \\\\ [])
        @probe :value
        def f(value, opts), do: {value, opts}
        """
      )
    end

    test "висячий атрибут — за ним нет def" do
      assert_compile_error(
        ~r/^Probe: @probe: висячий атрибут: за ним нет def$/,
        """
        def f(value), do: value
        @probe :value
        """
      )
    end

    test "динамическая голова без тела с атрибутом — CompileError" do
      assert_compile_error(
        ~r/^Probe: @probe: динамическая голова без тела не поддерживается$/,
        """
        name = :dynamic
        @probe :value
        def unquote(name)(value)
        """
      )
    end

    test "динамическая голова без тела без атрибута — Kernel.def как есть" do
      output =
        ExUnit.CaptureIO.capture_io(:stderr, fn ->
          assert_raise CompileError, ~r/cannot compile module /, fn ->
            compile("""
            name = :dynamic
            def unquote(name)(value)
            """)
          end
        end)

      assert output =~ "implementation not provided for predefined def dynamic/1"
    end

    test "повторный use владельца — CompileError" do
      assert_compile_error(
        ~r/^Probe: Core\.DefAnnotationTest\.Probe: повторный use владельца аннотации$/,
        ~s|use Core.DefAnnotationTest.Probe, attribute: :probe, label: "Probe"|
      )
    end

    test "атрибут, занятый другим владельцем, — CompileError" do
      assert_compile_error(
        ~r/^Probe: @a_tag: атрибут уже занят владельцем Core\.DefAnnotationTest\.ProbeA$/,
        ~s|use Core.DefAnnotationTest.Probe, attribute: :a_tag, label: "Probe"|,
        [],
        "Core.DefAnnotationTest.ProbeA"
      )
    end
  end

  describe "install" do
    test "обязательные attribute: и label:" do
      assert_compile_error(
        ~r/^DefAnnotation: нет обязательных опций: \[:label\]$/,
        "def f(value), do: value",
        attribute: :probe
      )
    end

    test "attribute: — атом" do
      assert_compile_error(
        ~r/^DefAnnotation: attribute: ожидается атом, получено "probe"$/,
        "def f(value), do: value",
        attribute: "probe",
        label: "Probe"
      )
    end

    test "options: — литеральный keyword" do
      assert_compile_error(
        ~r/^DefAnnotation: options: ожидается литеральный keyword, получено :bad$/,
        "def f(value), do: value",
        attribute: :probe,
        label: "Probe",
        options: :bad
      )
    end

    test "владелец обязан экспортировать declare/1 и wrap/3" do
      assert_compile_error(
        ~r/^DefAnnotation: модуль Core\.DefAnnotationTest\.NoWrap должен экспортировать wrap\/3$/,
        "def f(value), do: value",
        [attribute: :no_wrap, label: "NoWrap"],
        "Core.DefAnnotationTest.NoWrap"
      )
    end
  end

  # ---

  @probe_opts [attribute: :probe, label: "Probe"]

  defp assert_compile_error(message, body, opts \\ @probe_opts, owner \\ "Core.DefAnnotationTest.Probe") do
    assert_raise CompileError, message, fn -> compile_with(owner, body, opts) end
  end

  defp compile(body, opts \\ @probe_opts), do: compile_with("Core.DefAnnotationTest.Probe", body, opts)

  defp compile_with(owner, body, opts) do
    module = "Core.DefAnnotationTest.Compiled#{System.unique_integer([:positive])}"

    use_line =
      case opts do
        [] -> "use #{owner}"
        _ -> "use #{owner}, #{inspect(opts)}"
      end

    [{compiled, _binary}] =
      Code.compile_string("""
      defmodule #{module} do
        @moduledoc false
        #{use_line}
      #{body}
      end
      """)

    ExUnit.Callbacks.on_exit(fn ->
      :persistent_term.erase({compiled, :declare})
      :persistent_term.erase({compiled, :wrap})
    end)

    compiled
  end

  defp declares(module), do: read(module, :declare)

  defp wraps(module), do: read(module, :wrap)

  defp read(module, key), do: :persistent_term.get({module, key}, []) |> Enum.reverse()
end
