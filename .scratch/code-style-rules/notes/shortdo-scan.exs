defmodule Scan do
  @forms [:if, :unless, :with]
  @max 120

  def run(files) do
    files
    |> Enum.flat_map(&scan/1)
    |> Enum.group_by(& &1.kind, & &1)
  end

  defp scan(file) do
    src = File.read!(file)
    {ast, comments} = Code.string_to_quoted_with_comments!(src, columns: true, token_metadata: true)
    lines = src |> String.split("\n") |> List.to_tuple()

    {_, found} =
      Macro.prewalk(ast, [], fn
        {form, meta, args} = node, acc when form in @forms and is_list(args) ->
          case classify(file, form, meta, args, lines, comments) do
            nil -> {node, acc}
            item -> {node, [item | acc]}
          end

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp classify(file, form, meta, args, lines, comments) do
    kw = List.last(args)

    cond do
      not (is_list(kw) and Keyword.keyword?(kw) and Keyword.has_key?(kw, :do)) ->
        nil

      Keyword.has_key?(meta, :do) ->
        block(form, meta, kw, lines, comments, file)

      Keyword.has_key?(meta, :closing) ->
        nil

      true ->
        keyword(file, form, meta, kw, lines)
    end
  end

  defp keyword(file, form, meta, kw, lines) do
    line = meta[:line]
    blocks = for {key, value} <- kw, key in [:do, :else, :rescue, :catch, :after], do: {key, value}
    {starts, ends} = Enum.map(blocks, fn {_k, v} -> range(v) end) |> Enum.unzip()
    starts = Enum.reject(starts, &is_nil/1)

    same_line = length(Enum.uniq(starts)) != length(starts) or Enum.any?(starts, &(&1 == line))
    multiline = Enum.zip(starts, ends) |> Enum.filter(fn {s, e} -> s != e end)

    cond do
      multiline != [] ->
        {s, _e} = hd(multiline)
        %{kind: :keyword_multiline, file: file, line: line, form: form, text: line_text(lines, s)}

      same_line ->
        %{kind: :keyword_header, file: file, line: line, form: form, text: line_text(lines, line)}

      true ->
        nil
    end
  end

  defp block(form, meta, kw, lines, comments, file) do
    do_line = get_in(meta, [:do, :line])
    end_line = get_in(meta, [:end, :line])

    if inside_comment?(comments, do_line, end_line) do
      nil
    else
      blocks = for {key, value} <- kw, key in [:do, :else, :rescue, :catch, :after], do: {key, value}

      fits =
        Enum.all?(blocks, fn {_k, value} ->
          {s, e} = range(value)
          s == do_line + 1 and e == s and candidate_len(meta, s, lines) <= @max
        end)

      if fits,
        do: %{kind: :block, file: file, line: meta[:line], form: form, text: line_text(lines, meta[:line])}
    end
  end

  defp candidate_len(meta, line, lines) do
    body = line_text(lines, line) |> String.trim()
    indent = (meta[:column] || 1) - 1
    String.length(String.duplicate(" ", indent + 2) <> "do: " <> body)
  end

  defp inside_comment?(comments, from, to),
    do: Enum.any?(comments, &(&1.line > from and &1.line < to))

  # Границы выражения по meta всех узлов: двухэлементный тапл — не вызов, но линию даёт.
  defp range(ast) do
    {_ast, {min, max}} =
      Macro.prewalk(ast, {nil, 0}, fn node, {min, max} ->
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

          {node, {if(is_nil(min), do: line, else: min(min, line)), Kernel.max(max, top)}}
        else
          {node, {min, max}}
        end
      end)

    {min, max}
  end

  defp meta({_form, meta, _args}) when is_list(meta), do: meta
  defp meta(_), do: []

  defp line_text(lines, line) when is_integer(line) and line > 0 and line <= tuple_size(lines),
    do: elem(lines, line - 1)

  defp line_text(_lines, _line), do: ""
end

files = Path.wildcard("lib/**/*.ex") ++ Path.wildcard("test/**/*.{ex,exs}")
result = Scan.run(files)

for {kind, items} <- Enum.sort_by(result, &elem(&1, 0)) do
  :io.format("~s: ~p~n", [kind, length(items)])
end

File.write!(
  "shortdo-inventory.txt",
  result
  |> Enum.flat_map(fn {kind, items} ->
    Enum.map(items, &"#{kind}\t#{&1.file}:#{&1.line}\t#{&1.form}\t#{&1.text}")
  end)
  |> Enum.sort()
  |> Enum.join("\n")
)
