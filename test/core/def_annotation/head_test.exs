defmodule Core.DefAnnotation.HeadTest do
  use ExUnit.Case,
    async: true

  alias Core.DefAnnotation.Head

  describe "args/1" do
    test "снимает when и отдаёт аргументы" do
      assert strings(Head.args(head("f(a, b) when is_integer(a)"))) == ["a", "b"]
    end

    test "оставляет умолчание \\\\ как написано" do
      assert strings(Head.args(head("f(a, b \\\\ 1)"))) == ["a", "b \\\\ 1"]
    end

    test "у головы-атома аргументов нет" do
      assert Head.args(head("f")) == []
    end
  end

  describe "guards/1" do
    test "без when — пустой список" do
      assert Head.guards(head("f(a)")) == []
    end

    test "отдаёт одиночный конъюнкт" do
      assert strings(Head.guards(head("f(a) when is_integer(a)"))) == ["is_integer(a)"]
    end

    test "разворачивает and" do
      assert strings(Head.guards(head("f(a) when is_integer(a) and a > 0"))) ==
               ["is_integer(a)", "a > 0"]
    end

    test "разворачивает вложенный and" do
      assert strings(Head.guards(head("f(a) when is_integer(a) and a > 0 and is_atom(b)"))) ==
               ["is_integer(a)", "a > 0", "is_atom(b)"]
    end

    test "собирает конъюнкты нескольких when" do
      assert strings(Head.guards(head("f(a) when is_integer(a) when a > 0"))) ==
               ["is_integer(a)", "a > 0"]
    end
  end

  describe "last_arg/1" do
    test "отдаёт последний аргумент" do
      assert Head.last_arg(head("f(a, b)")) |> Macro.to_string() == "b"
    end

    test "снимает умолчание" do
      assert Head.last_arg(head("f(a, b \\\\ 1)")) |> Macro.to_string() == "b"
    end

    test "у головы-атома — nil" do
      assert Head.last_arg(head("f")) == nil
    end

    test "игнорирует when" do
      assert Head.last_arg(head("f(a, b) when is_integer(a)")) |> Macro.to_string() == "b"
    end
  end

  describe "vars/1" do
    test "отдаёт переменные аргументов" do
      assert Head.vars(head("f(a, b)")) == [:a, :b]
    end

    test "не входят `_` и запиненные переменные" do
      assert Head.vars(head("f(_, _x)")) == [:_x]
      assert Head.vars(head("f(^key)")) == []
      assert Head.vars(head("f(%{key: ^key, value: value})")) == [:value]
    end

    test "снимает умолчание и не сканирует его выражение" do
      assert Head.vars(head("f(a, opts \\\\ default)")) == [:a, :opts]
    end

    test "деструктуризация даёт все переменные" do
      assert Head.vars(head("f(%{id: id, other: _}, {:ok, value}, [h | t])")) ==
               [:id, :value, :h, :t]
    end

    test "struct и литералы без переменных — пусто" do
      assert Head.vars(head("f(%User{}, 1, :atom, \"text\", [], {})")) == []
    end

    test "магическая переменная в struct не считается переменной паттерна" do
      assert Head.vars(head("f(%__MODULE__{id: id})")) == [:id]
    end

    test "деструктуризация бинарника и размер не связывают лишних переменных" do
      assert Head.vars(head("f(<<x::8, rest::binary>>)")) == [:x, :rest]
      assert Head.vars(head("f(<<x::size(n)>>)")) == [:x]
    end

    test "struct с переменной в паттерне" do
      assert Head.vars(head("f(%User{name: name}, %User{} = user)")) == [:name, :user]
    end

    test "повторная переменная входит один раз" do
      assert Head.vars(head("f(x, x)")) == [:x]
    end

    test "guards не входят в переменные паттернов" do
      assert Head.vars(head("f(a) when is_atom(b)")) == [:a]
    end

    test "у головы-атома переменных нет" do
      assert Head.vars(head("f")) == []
    end
  end

  # ---

  defp head(source), do: Code.string_to_quoted!(source)

  defp strings(asts), do: Enum.map(asts, &Macro.to_string/1)
end
