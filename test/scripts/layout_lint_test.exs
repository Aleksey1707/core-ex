defmodule LayoutLintTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  @script Path.expand("../../scripts/layout_lint.exs", __DIR__)

  test "переменная `quote` — не форма `quote`", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      def total(quote), do: amount(quote)

      # ---

      defp amount(quote), do: quote.amount
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "порядок блока описания соблюдён", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Сложить."
      @deprecated "Использовать `add/2`."
      @since "1.0.0"
      @impl true
      @spec add(integer(), integer()) :: integer()
      def add(a, b), do: a + b
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "`@impl` ниже `@spec` — нарушение порядка", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Сложить."
      @spec add(integer(), integer()) :: integer()
      @impl true
      def add(a, b), do: a + b
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "`@impl` стоит ниже `@spec`"
    assert out =~ "«Порядок блока»"
  end

  test "`@spec` между `@impl` и `def` — чисто", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Сложить."
      @impl true
      @spec add(integer(), integer()) :: integer()
      def add(a, b), do: a + b
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "пустая строка при однострочной spec и одной клаузе — нарушение", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @spec add(integer(), integer()) :: integer()

      def add(a, b), do: a + b
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "лишняя пустая строка после блока описания"
  end

  test "нет пустой строки при двух клаузах — нарушение", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Разобрать вход."
      @impl true
      def parse({:ok, data}), do: data
      def parse({:error, _reason}), do: nil
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "нет пустой строки после блока описания"
    assert out =~ "больше одной клаузы"
  end

  test "`@impl` без spec и с одной клаузой — впритык", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Разобрать вход."
      @impl true
      def parse({:ok, data}), do: data
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "нужна пустая строка при многострочной spec", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Сложить."
      @impl true
      @spec add(
              integer(),
              integer()
            ) :: integer()
      def add(a, b), do: a + b
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "нет пустой строки после блока описания"
    assert out =~ "`@spec` многострочная"
  end

  test "heredoc `@doc` и многострочная spec не путают границы", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc \"\"\"
      Сложить.

      Пример:

          iex> 1
      \"\"\"
      @impl true
      @spec add(
              integer(),
              integer()
            ) :: integer()

      def add(a, b), do: a + b
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "пустая строка внутри блока атрибутов: `@doc` → `@impl` — нарушение", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Сложить."

      @impl true
      def add(a, b), do: a + b
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "пустая строка внутри блока атрибутов"
  end

  test "пустая строка внутри блока атрибутов: `@spec` → `@impl` — нарушение", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Разобрать."
      @spec parse(term()) :: term()

      @impl true
      def parse(term), do: term
    end
    """)

    assert {out, status} = lint(dir)
    assert status != 0
    assert out =~ "пустая строка внутри блока атрибутов"
  end

  test "пустая строка внутри блока атрибутов: `@impl` → `@spec` — нарушение", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Разобрать."
      @impl true

      @spec parse(term()) :: term()
      def parse(term), do: term
    end
    """)

    assert {out, 1} = lint(dir)
    assert out =~ "пустая строка внутри блока атрибутов"
  end

  test "блок атрибутов и пустая строка после него — чисто", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @doc "Разобрать вход."
      @impl true
      @spec parse(term()) :: term()

      def parse({:ok, data}), do: data
      def parse({:error, _reason}), do: nil
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  test "`@moduledoc` не открывает блок атрибутов — чисто", %{tmp_dir: dir} do
    write(dir, "lib/a.ex", """
    defmodule A do
      @moduledoc false

      @doc "Разобрать."
      def parse(term), do: term
    end
    """)

    assert {out, 0} = lint(dir)
    assert out =~ "нарушений нет"
  end

  defp write(dir, path, source) do
    path = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, source)
  end

  defp lint(dir), do: System.cmd("elixir", [@script], cd: dir, env: bare_env(), stderr_to_stdout: true)

  defp bare_env do
    for {name, _value} <- System.get_env(), name not in ~w(PATH HOME LANG LC_ALL LC_CTYPE), into: %{}, do: {name, nil}
  end
end
