defmodule Core.Otel.SpanTest do
  # Экспортёр span'ов — глобальный ресурс SDK.
  use ExUnit.Case,
    async: false

  alias Core.Error
  alias Core.Otel
  alias Core.OtelFixture

  setup do
    :ok = OtelFixture.attach()
    :ok
  end

  defmodule Subject do
    @moduledoc false

    use Core.Otel.Span

    require Core.Error

    @span "explicit name"
    def explicit(value), do: value

    @span []
    def default(value), do: value

    @span [name: "keyword name"]
    def keyword_name(value), do: value

    @span [kind: :client, attributes: %{"my.attr" => 3}]
    def with_options(value), do: value

    @span [attributes: %{"private.attr" => "yes"}]
    defp private(value), do: value

    def call_private(value), do: private(value)

    @span []
    def same(value), do: value

    @span []
    defp same(left, right), do: left + right

    def call_same(left, right), do: same(left, right)

    @span []
    def result(value), do: {:ok, value}

    @span []
    def app_error, do: {:error, Core.Error.app(code: :failed, ns: :span_test, message: "failed")}

    @span []
    def domain_error, do: {:error, Core.Error.domain(code: :invalid, ns: :span_test, message: "invalid")}

    @span []
    def raises do
      raise_here()
      :ok
    end

    defp raise_here, do: raise("boom")

    @span []
    def exits, do: exit(:boom)

    @span []
    def throws, do: throw(:halt)
  end

  defmodule WithOptions do
    @moduledoc false

    use Core.Options
    use Core.Otel.Span

    @opts_schema [size: [type: :pos_integer, default: 1, doc: "Размер."]]

    @doc """
    Вернуть значение и размер.

    ## Опции

    #{Core.Options.docs(@opts_schema)}
    """
    @span []
    def run(value, opts \\ []) do
      {value, opts[:size]}
    end
  end

  describe "имя span'а" do
    test "строка задаёт имя как есть" do
      assert Subject.explicit(:value) == :value

      span = OtelFixture.drain() |> OtelFixture.find("explicit name")

      assert span.kind == :internal
      assert span.attributes == %{}
      assert span.status == :undefined
    end

    test "дефолт — модуль, функция и арность" do
      assert Subject.default(:value) == :value

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.default/1")

      assert span.kind == :internal
      assert span.attributes == %{}
    end
  end

  test "keyword name задаёт имя" do
    assert Subject.keyword_name(:value) == :value

    assert OtelFixture.drain() |> OtelFixture.find("keyword name")
  end

  test "одно имя и разная арность дают разные имена span'ов" do
    assert Subject.same(:value) == :value
    assert Subject.call_same(1, 2) == 3

    spans = OtelFixture.drain()

    assert OtelFixture.find(spans, "Core.Otel.SpanTest.Subject.same/1")
    assert OtelFixture.find(spans, "Core.Otel.SpanTest.Subject.same/2")
  end

  test "схема опций и span в одном модуле" do
    assert WithOptions.run(:value) == {:value, 1}

    assert OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.WithOptions.run/2")
  end

  test "scope — модуль функции" do
    # Тестовый модуль не входит в OTP-приложение: SDK не знает его приложение.
    :ok = OtelFixture.put_application(Subject, :span_test_app)

    assert Subject.default(:value) == :value

    span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.default/1")

    assert span.scope == "span_test_app"
  end

  test "kind и статические атрибуты уходят в span" do
    assert Subject.with_options(:value) == :value

    span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.with_options/1")

    assert span.kind == :client
    assert span.attributes == %{"my.attr" => 3}
  end

  test "span приватной функции" do
    assert Subject.call_private(:value) == :value

    span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.private/1")

    assert span.attributes == %{"private.attr" => "yes"}
  end

  test "span — дочерний span'у вызывающего" do
    Otel.span("parent", fn -> Subject.explicit(:value) end)

    spans = OtelFixture.drain()
    parent = OtelFixture.find(spans, "parent")
    child = OtelFixture.find(spans, "explicit name")

    assert child.parent_span_id == parent.span_id
  end

  test "результат функции не меняется" do
    assert Subject.result(:value) == {:ok, :value}

    span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.result/1")

    assert span.status == :undefined
  end

  describe "ошибки сборки" do
    test "форма значения" do
      for value <- ["nil", "123", "{:name, []}", "[\"not keyword\"]"] do
        assert_compile_error(~r/^Span: f\/1: @span: /, """
        @span #{value}
        def f(value), do: value
        """)
      end
    end

    test "имя" do
      for value <- [~s|""|, ":name"] do
        assert_compile_error(~r/^Span: f\/1: @span: имя — непустая строка/, """
        @span [name: #{value}]
        def f(value), do: value
        """)
      end
    end

    test "kind" do
      assert_compile_error(~r/^Span: f\/1: @span: kind:/, """
      @span [kind: :trace]
      def f(value), do: value
      """)
    end

    test "attributes" do
      assert_compile_error(~r/^Span: f\/1: @span: attributes: ожидается карта/, """
      @span [attributes: []]
      def f(value), do: value
      """)

      assert_compile_error(~r/^Span: f\/1: @span: attributes: ключи — строки/, """
      @span [attributes: %{atom: 1}]
      def f(value), do: value
      """)
    end

    test "ключи" do
      assert_compile_error(~r/^Span: f\/1: @span: неизвестные ключи: \[:unknown\]$/, """
      @span [unknown: 1]
      def f(value), do: value
      """)

      assert_compile_error(~r/^Span: f\/1: @span: повтор ключей: \[:name\]$/, """
      @span [name: "one", name: "two"]
      def f(value), do: value
      """)
    end

    test "над defmacro" do
      assert_compile_error(~r/^Span: m\/1: @span стоит над defmacro: аннотация — только у def, defp$/, """
      @span []
      defmacro m(value), do: value
      """)
    end

    test "над defdelegate" do
      assert_compile_error(~r/^Span: f\/1: @span стоит над def, раскрытым мимо движка/, """
      @span []
      defdelegate f(value), to: Keyword, as: :keys
      """)
    end

    test "над defguard" do
      assert_compile_error(~r/^Span: positive\/1: @span стоит над /, """
      @span []
      defguard positive(value) when is_integer(value) and value > 0
      """)
    end

    test "use с опциями" do
      module = "Core.Otel.SpanTest.CompiledUse#{System.unique_integer([:positive])}"

      assert_raise CompileError, ~r/^Span: неизвестные опции: \[:kind\]$/, fn ->
        Code.compile_string("""
        defmodule #{module} do
          use Core.Otel.Span, kind: :client
        end
        """)
      end
    end
  end

  describe "ошибки" do
    test "app-ошибка отмечает span" do
      assert {:error, %Error{kind: :app, code: :failed}} = Subject.app_error()

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.app_error/0")

      assert span.attributes["error.type"] == "span_test/failed"
      assert span.attributes["core.error.kind"] == "app"
      assert span.status == {:error, "failed"}
    end

    test "доменный отказ статус не меняет" do
      assert {:error, %Error{kind: :domain, code: :invalid}} = Subject.domain_error()

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.domain_error/0")

      assert span.status == :undefined
      refute Map.has_key?(span.attributes, "error.type")
    end

    test "исключение записывается, поднимается и сохраняет стек" do
      stacktrace =
        try do
          Subject.raises()
        rescue
          error in RuntimeError ->
            assert error.message == "boom"
            __STACKTRACE__
        end

      assert [{Core.Otel.SpanTest.Subject, :raise_here, 0, _location} | _] = stacktrace

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.raises/0")

      assert span.attributes["error.type"] == "RuntimeError"
      assert span.status == {:error, "RuntimeError"}
    end

    test "exit записывается и поднимается" do
      assert catch_exit(Subject.exits()) == :boom

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.exits/0")

      assert span.attributes["error.type"] == "exit"
      assert span.status == {:error, "exit"}
    end

    test "throw не отмечает span" do
      assert catch_throw(Subject.throws()) == :halt

      span = OtelFixture.drain() |> OtelFixture.find("Core.Otel.SpanTest.Subject.throws/0")

      assert span.status == :undefined
      refute Map.has_key?(span.attributes, "error.type")
    end
  end

  test "без SDK — no-op" do
    previous = :opentelemetry.get_tracer()
    true = :opentelemetry.set_default_tracer({:otel_tracer_noop, []})
    on_exit(fn -> :opentelemetry.set_default_tracer(previous) end)

    assert Subject.default(:value) == :value
    assert OtelFixture.drain() == []
  end

  defp assert_compile_error(message, body) do
    assert_raise CompileError, message, fn -> compile(body) end
  end

  defp compile(body) do
    module = "Core.Otel.SpanTest.Compiled#{System.unique_integer([:positive])}"

    Code.compile_string("""
    defmodule #{module} do
      @moduledoc false
      use Core.Otel.Span

    #{body}
    end
    """)
  end
end
