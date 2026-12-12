defmodule Core.DefAnnotationTest do
  use ExUnit.Case,
    async: true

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

    defmacro __using__(opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, [attribute: :a_tag, label: "A"] ++ opts)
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

    defmacro __using__(opts) do
      Core.DefAnnotation.install(__CALLER__, __MODULE__, [attribute: :b_tag, label: "B"] ++ opts)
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

        defp generated_private(value), do: {:private, value}
        def call_generated(value), do: generated_private(value)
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

  describe "defp" do
    test "каждая клауза обёрнута, declare один раз" do
      module =
        compile(
          """
          @probe :one
          defp f(:a), do: :a
          defp f(:b), do: :b
          def call(value), do: f(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      state = %{value: :one, function: {:f, 1}, options: []}

      assert module.call(:a) == {:probe, :one, state, :a}
      assert module.call(:b) == {:probe, :one, state, :b}

      assert [declared] = declares(module)
      assert declared.function == {:f, 1}

      assert [first, second] = wraps(module)
      assert first.state == state
      assert second.state == state
    end

    test "guards и умолчания" do
      module =
        compile(
          """
          @probe :guarded
          defp f(value) when is_integer(value), do: {:int, value}
          defp f(value), do: {:other, value}
          def call(value), do: f(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      state = %{value: :guarded, function: {:f, 1}, options: []}

      assert module.call(1) == {:probe, :guarded, state, {:int, 1}}
      assert module.call(:x) == {:probe, :guarded, state, {:other, :x}}

      assert [declared] = declares(module)
      assert declared.function == {:f, 1}
    end

    test "голова без тела объявляет полную арность, клаузы находят state" do
      module =
        compile(
          """
          @probe :head
          defp h(value, opts \\\\ [])
          defp h(1, opts), do: {:one, opts}
          defp h(value, opts), do: {:other, value, opts}
          def call(value), do: h(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      state = %{value: :head, function: {:h, 2}, options: []}

      assert module.call(1) == {:probe, :head, state, {:one, []}}
      assert module.call(2) == {:probe, :head, state, {:other, 2, []}}

      assert [declared] = declares(module)
      assert declared.function == {:h, 2}
      assert declared.env_function == nil
    end

    test "динамическая голова с телом" do
      module =
        compile(
          """
          name = :secret
          @probe :dynamic
          defp unquote(name)(value), do: {:body, value}
          def call(value), do: secret(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      state = %{value: :dynamic, function: {:secret, 1}, options: []}

      assert module.call(1) == {:probe, :dynamic, state, {:body, 1}}
      assert [%{function: {:secret, 1}}] = wraps(module)
    end

    test "неявный try остаётся внутри обёртки" do
      module =
        compile(
          """
          @probe :handled
          defp f(value) do
            raise ArgumentError, "boom"
          rescue
            ArgumentError -> {:rescued, value}
          end
          def call(value), do: f(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      assert {:probe, :handled, _state, {:rescued, 1}} = module.call(1)

      assert [wrapped] = wraps(module)
      assert {:try, _, _} = wrapped.body
    end

    test "nil — значение атрибута" do
      module =
        compile(
          """
          @probe nil
          defp f(value), do: value
          def call(value), do: f(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      state = %{value: nil, function: {:f, 1}, options: []}

      assert module.call(:ok) == {:probe, nil, state, :ok}
    end

    test "def и defp одного имени с разными арностями — независимые состояния" do
      module =
        compile(
          """
          @probe :pub
          def f(value), do: {:pub, value}

          @probe :priv
          defp f(left, right), do: {:priv, left, right}
          def call(left, right), do: f(left, right)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:def, :defp]
        )

      assert {:probe, :pub, _state, {:pub, 1}} = module.f(1)
      assert {:probe, :priv, _state, {:priv, 1, 2}} = module.call(1, 2)

      assert Enum.map(declares(module), & &1.function) == [{:f, 1}, {:f, 2}]
    end

    test "defp без атрибута в модуле с [:def] — прозрачно" do
      module =
        compile("""
        defp secret(value), do: value + 1
        def call(value), do: secret(value)
        """)

      assert module.call(1) == 2
      assert declares(module) == []
      assert wraps(module) == []
    end

    test "def без атрибута в модуле с [:defp] — прозрачно" do
      module =
        compile(
          """
          @probe :priv
          defp f(value), do: value
          def plain(value), do: value
          def call(value), do: f(value)
          """,
          attribute: :probe,
          label: "Probe",
          kinds: [:defp]
        )

      assert module.plain(1) == 1
      assert length(declares(module)) == 1
    end

    test "defp из quote модуля с движком в модуле без install — обычный Kernel.defp" do
      assert Plain.call_generated(1) == {:private, 1}
    end

    test "@doc над defp видит declare до отбрасывания" do
      {module, output} =
        ExUnit.CaptureIO.with_io(:stderr, fn ->
          compile(
            """
            @probe :documented
            @doc "Описание f."
            defp f(value), do: value
            def call(value), do: f(value)
            """,
            attribute: :probe,
            label: "Probe",
            kinds: [:defp]
          )
        end)

      assert output =~ "@doc attribute is always discarded"

      assert [declared] = declares(module)
      assert {_line, "Описание f."} = declared.doc
    end
  end

  describe "kinds:" do
    test "форма списка: не список, пустой, повтор, неизвестный вид" do
      for {kinds, text} <- [
            {:def, "ожидается непустой список видов, получено :def"},
            {[], "ожидается непустой список видов, получено []"},
            {[:def, :def], "ожидается список без повторов, получено [:def, :def]"},
            {[:defmacro], "неизвестные виды: [:defmacro]"}
          ] do
        assert_compile_error(
          ~r/^DefAnnotation: kinds: #{Regex.escape(text)}$/,
          "def f(value), do: value",
          attribute: :probe,
          label: "Probe",
          kinds: kinds
        )
      end
    end

    test "kinds: — литерал" do
      assert_compile_error_raw(
        ~r/^DefAnnotation: kinds: ожидается литерал, получено @kinds_attr$/,
        """
        @kinds_attr [:def]
        use Core.DefAnnotationTest.Probe, attribute: :probe, label: "Probe", kinds: @kinds_attr
        """
      )
    end

    test "сигил ~w()a раскрывается в литерал" do
      module =
        compile_raw("""
        use Core.DefAnnotationTest.Probe,
          attribute: :probe,
          label: "Probe",
          kinds: ~w(def defp)a

        @probe :both
        defp g(value), do: value
        def call(value), do: g(value)
        """)

      assert {:probe, :both, _state, 1} = module.call(1)
    end

    test "чужой вид отклоняется, виды в тексте — канонического порядка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над def: аннотация — только у defp$/,
        "@probe :value\ndef f(value), do: value",
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )

      for kinds <- [[:def, :defp], [:defp, :def]] do
        assert_compile_error(
          ~r/^Probe: m\/1: @probe стоит над defmacro: аннотация — только у def, defp$/,
          "@probe :value\ndefmacro m(value), do: value",
          attribute: :probe,
          label: "Probe",
          kinds: kinds
        )
      end

      assert_compile_error(
        ~r/^Probe: m\/1: @probe стоит над defmacro: аннотация — только у defp$/,
        "@probe :value\ndefmacro m(value), do: value",
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "отказ вида выигрывает у отказа динамической головы" do
      assert_compile_error(
        ~r/^Probe: @probe: @probe стоит над defp: аннотация — только у def$/,
        """
        name = :dynamic
        @probe :value
        defp unquote(name)(value)
        """,
        attribute: :probe,
        label: "Probe"
      )
    end

    test "Kernel.defp с атрибутом — kinds-текст" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над defp: аннотация — только у def$/,
        """
        @probe :value
        Kernel.defp f(value), do: value
        def g(value), do: f(value)
        """,
        attribute: :probe,
        label: "Probe"
      )
    end

    test "defp без do: с атрибутом — раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над defp, раскрытым мимо движка \(Kernel\.defp, тело не do:\)$/,
        """
        @probe :value
        defp f(value), rescue: value
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "defp без do: у владельца [:def] — отказ вида" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над defp: аннотация — только у def$/,
        """
        @probe :value
        defp f(value), rescue: value
        """,
        attribute: :probe,
        label: "Probe"
      )
    end

    test "Kernel.defp у владельца [:defp] — раскрыт мимо движка" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe стоит над defp, раскрытым мимо движка \(Kernel\.defp, тело не do:\)$/,
        """
        @probe :value
        Kernel.defp f(value), do: value
        def g(value), do: f(value)
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "несколько владельцев с разными kinds: импорт не вытесняется" do
      module =
        compile_raw("""
        use Core.DefAnnotationTest.ProbeA, kinds: [:def]
        use Core.DefAnnotationTest.ProbeB, kinds: [:defp]

        @a_tag :pub
        def f(value), do: value

        @b_tag :priv
        defp g(value), do: value
        def call(value), do: g(value)
        """)

      assert {:a, :pub, :pub, 1} = module.f(1)
      assert {:b, :priv, :priv, 1} = module.call(1)

      assert_compile_error_raw(
        ~r/^B: f\/1: @b_tag стоит над def: аннотация — только у defp$/,
        """
        use Core.DefAnnotationTest.ProbeA, kinds: [:def]
        use Core.DefAnnotationTest.ProbeB, kinds: [:defp]

        @b_tag :priv
        def f(value), do: value
        """
      )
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

    test "defp: атрибут перед второй клаузой" do
      assert_compile_error(
        ~r/^Probe: f\/1: @probe ставится перед первой клаузой функции$/,
        """
        defp f(:a), do: :a
        @probe :value
        defp f(:b), do: :b
        def call(value), do: f(value)
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "defp: атрибут между головой без тела и клаузой" do
      assert_compile_error(
        ~r/^Probe: f\/2: @probe ставится перед головой функции$/,
        """
        defp f(value, opts \\\\ [])
        @probe :value
        defp f(value, opts), do: {value, opts}
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "defp: висячий атрибут — за ним нет def" do
      assert_compile_error(
        ~r/^Probe: @probe: висячий атрибут: за ним нет def$/,
        """
        defp f(value), do: value
        def call(value), do: f(value)
        @probe :value
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
      )
    end

    test "defp: динамическая голова без тела с атрибутом" do
      assert_compile_error(
        ~r/^Probe: @probe: динамическая голова без тела не поддерживается$/,
        """
        name = :dynamic
        @probe :value
        defp unquote(name)(value)
        """,
        attribute: :probe,
        label: "Probe",
        kinds: [:defp]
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

  defp assert_compile_error_raw(message, body) do
    assert_raise CompileError, message, fn -> compile_raw(body) end
  end

  defp compile(body, opts \\ @probe_opts), do: compile_with("Core.DefAnnotationTest.Probe", body, opts)

  defp compile_raw(body), do: compile_body(body)

  defp compile_with(owner, body, opts) do
    use_line =
      case opts do
        [] -> "use #{owner}"
        _ -> "use #{owner}, #{inspect(opts)}"
      end

    compile_body("#{use_line}\n#{body}")
  end

  defp compile_body(body) do
    module = "Core.DefAnnotationTest.Compiled#{System.unique_integer([:positive])}"

    [{compiled, _binary}] =
      Code.compile_string("""
      defmodule #{module} do
        @moduledoc false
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
