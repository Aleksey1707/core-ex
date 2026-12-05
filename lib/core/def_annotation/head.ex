defmodule Core.DefAnnotation.Head do
  @moduledoc """
  Разбор головы функции для владельцев аннотаций `Core.DefAnnotation`.

  Голова — AST вызова функции, каким его видят владельцы аннотаций: `{name, meta, args}` или
  `{name, meta, args} when guard`; у головы без аргументов (`def f`) вместо списка аргументов
  стоит `nil`. Модуль не разбирает тело и не зависит от движка: это чистые функции над AST.

  `args/1` снимает `when` и отдаёт аргументы, `\\\\` остаются как написаны в исходнике.
  `guards/1` отдаёт конъюнкты `when`: `and` развёрнут в плоский список, без `when` — `[]`.
  `last_arg/1` отдаёт последний аргумент со снятым `\\\\`; без аргументов — `nil`.
  `vars/1` отдаёт имена переменных, связываемых паттернами аргументов: `_` и запиненные `^var`
  не входят, `\\\\` снимается, деструктуризация даёт все переменные. Имена уникальны и идут
  в порядке первого появления.

  ```text
  head = Core.DefAnnotation.Head
  head.args(quote do: f(a, b))                                  #=> [a, b]
  head.guards(quote do: f(a) when is_atom(a) and a != nil)      #=> [is_atom(a), a != nil]
  head.last_arg(quote do: f(a, b \\\\ 1))                        #=> b
  head.vars(quote do: f(%{id: id}, _))                          #=> [:id]
  ```
  """

  @special_vars ~w(__MODULE__ __DIR__ __ENV__ __CALLER__ __STACKTRACE__)a

  @doc """
  Аргументы головы без `when`.

  Умолчание `\\\\` остаётся в AST как написано; у головы-атома (`def f`) аргументов нет — `[]`.

  ```text
  Core.DefAnnotation.Head.args(quote do: f(a, b))         #=> [a, b]
  Core.DefAnnotation.Head.args(quote do: f(a) when is_atom(a)) #=> [a]
  ```
  """
  @spec args(Macro.t()) :: [Macro.t()]

  def args({:when, _meta, [head | _guards]}), do: args(head)
  def args({_callee, _meta, args}) when is_list(args), do: args
  def args({_callee, _meta, _context}), do: []
  def args(name) when is_atom(name), do: []

  @doc """
  Конъюнкты `when`, `and` развёрнут в плоский список.

  Без `when` — `[]`; несколько `when` подряд дают объединение их конъюнктов.

  ```text
  Core.DefAnnotation.Head.guards(quote do: f(a) when is_integer(a) and a > 0)
  #=> [is_integer(a), a > 0]
  ```
  """
  @spec guards(Macro.t()) :: [Macro.t()]

  def guards({:when, _meta, [head | guard_terms]}),
    do: guards(head) ++ Enum.flat_map(guard_terms, &conjuncts/1)

  def guards(_head), do: []

  @doc """
  Последний аргумент головы без `when`; умолчание `\\\\` снято.

  Без аргументов — `nil`.

  ```text
  Core.DefAnnotation.Head.last_arg(quote do: f(a, b \\\\ 1)) #=> b
  ```
  """
  @spec last_arg(Macro.t()) :: Macro.t() | nil

  def last_arg(head) do
    case args(head) do
      [] -> nil
      args -> strip_default(List.last(args))
    end
  end

  @doc """
  Имена переменных, связываемых паттернами аргументов, в порядке первого появления.

  `_` и переменные под pin (`^var`) не входят; умолчание `\\\\` не сканируется; литералы,
  алиасы и struct без переменных дают `[]`. Повторная переменная входит один раз.

  ```text
  Core.DefAnnotation.Head.vars(quote do: f(%{id: id}, _)) #=> [:id]
  ```
  """
  @spec vars(Macro.t()) :: [atom()]

  def vars(head) do
    head
    |> args()
    |> Enum.flat_map(&pattern_vars/1)
    |> Enum.uniq()
  end

  # ---

  defp strip_default({:\\, _meta, [pattern, _default]}), do: pattern
  defp strip_default(pattern), do: pattern

  defp conjuncts({:and, _meta, [left, right]}), do: conjuncts(left) ++ conjuncts(right)
  defp conjuncts({:when, _meta, [left, right]}), do: conjuncts(left) ++ conjuncts(right)
  defp conjuncts(guard), do: [guard]

  defp pattern_vars({:^, _meta, _args}), do: []
  defp pattern_vars({:\\, _meta, [pattern, _default]}), do: pattern_vars(pattern)
  defp pattern_vars({:@, _meta, _args}), do: []
  defp pattern_vars({:unquote, _meta, _args}), do: []
  defp pattern_vars({:"::", _meta, [pattern, _spec]}), do: pattern_vars(pattern)

  defp pattern_vars({name, _meta, context})
       when is_atom(name) and is_atom(context) and name not in [:_] and name not in @special_vars do
    [name]
  end

  defp pattern_vars({left, right}), do: pattern_vars(left) ++ pattern_vars(right)

  defp pattern_vars(list) when is_list(list),
    do: Enum.flat_map(list, &pattern_vars/1)

  defp pattern_vars({callee, _meta, args}) when is_atom(callee) and is_list(args),
    do: Enum.flat_map(args, &pattern_vars/1)

  defp pattern_vars(_other), do: []
end
