# Проверка свода правил на соответствие стандарту: форма файлов, карта свода, доставка
# скиллами и импортами, разрешимость ссылок, нейтральность доставки для агентов.
#
#   elixir scripts/rules_lint.exs                       # библиотека (цель `make rules-check`)
#   elixir deps/core/scripts/rules_lint.exs --consumer   # приложение-потребитель
#
# Режим библиотеки проверяет два яруса разом: `docs/rules` по стандарту `docs/rules/00-index.md`
# и ярус потребителя `docs/rules/app` по стандарту `docs/rules/app/00-index.md` — та же форма,
# своя карта, скиллов нет, путей модулей с корнем конкретного приложения быть не должно. Плюс
# нейтральность доставки: вход — `AGENTS.md`, скиллы — `.agents/skills`, `.claude/skills` — только
# симлинк на канон, файлов инструкций конкретного инструмента нет (ADR-0106). Режим потребителя
# проверяет локальный свод `docs/rules`: его форму, индекс, карты и то, что ссылки на оба
# приехавших яруса разрешаются, а скиллы ведут на все файлы темы — и у тем ярусов, которых
# в локальном своде нет. Агентские файлы потребителя — его собственные, нейтральность там
# не проверяется.
#
# Адресация ссылок общая для обоих режимов (`docs/rules/app/00-index.md`, «Адресация ссылок»):
# сосед по ярусу — именем файла, другой ярус — путём от корня потребителя (`deps/core/…`).
# В библиотеке префикс отбрасывается, и тот же путь разрешается в `docs/rules` и
# `docs/rules/app`. Стандарт ввела библиотека, поэтому инструмент живёт здесь: потребитель
# зовёт скрипт из `deps/core/scripts/`, своей копии не держит.

defmodule RulesLint do
  @moduledoc false

  @dir "docs/rules"
  @app_dir "docs/rules/app"
  @dep_dir "deps/core/docs/rules"
  @dep_app_dir "deps/core/docs/rules/app"
  @skills_dir ".agents/skills"
  @shim ".claude/skills"
  @entry "AGENTS.md"
  # Файлы инструкций конкретного инструмента: вход один — `AGENTS.md` (ADR-0106).
  @forbidden ~w(
    CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md .cursorrules
    .github/copilot-instructions.md GEMINI.md .windsurfrules .clinerules
  )
  @cursor_rules ".cursor/rules/*.mdc"
  @adr_dir "docs/adr"
  @dep_adr_dir "deps/core/docs/adr"
  @makefile "Makefile"
  @index "00-index.md"
  @always_on "20-agreements.md"
  @header_keys ["**Область.**", "**Читать перед.**", "**Словарь.**"]
  @tail "## Связанные правила"
  @max_len 100

  @vague [~r/по возможности/iu, ~r/желательн/iu, ~r/старайтесь/iu]

  # Фразы, которыми проговаривается отсутствие проверки (`00-index.md`, «Оформление»). Список узкий:
  # те же слова описывают поведение кода («плаг права не проверяет») и обоснование нормы («через
  # модуль-переменную сборка не проверяет вовсе»), а их проверка не различает.
  @unchecked [
    ~r/сборка( (его|этого|их))? не (ловит|проверяет)(?=\s*([.;|]|$))/iu,
    ~r/дополнительно не проверяет/iu,
    ~r/(правилом|линтером|сборкой) не проверяется/iu,
    ~r/линтер[^.;:]* не проверяет/iu
  ]
  @modality ~r/\b(MUST|SHOULD|MAY)\b/

  @link ~r/`(\d\d-[a-z0-9-]+\.md)`/
  @adr_number ~r/(?<![\w-])ADR-(\d{4})(?!\d)/
  @adr_path ~r/((?:deps\/core\/)?docs\/adr\/\d{4}-[A-Za-z0-9._-]+\.md)/
  @make_target ~r/(?<![\w-])make ([a-z][a-z0-9-]*)/
  @test_path ~r/(?<![\w\/])((?:deps\/core\/)?test\/[A-Za-z0-9_.\/-]+\.exs)/
  @mix_test ~r/`mix test ([^`\s]+)`/
  @fence ~r/^\s*`{3,}/
  @fence_after_code ~r/^\s*[^\s`].*`{3,}\s*$/
  @example_span ~r/``.+?``/
  @bare_path ~r/`(docs\/rules\/(?:app\/)?\d\d-[a-z0-9-]+\.md)`/

  # Корень цепочки модулей в ярусе потребителя: либо библиотека, либо плейсхолдер приложения,
  # либо внешняя зависимость, либо конвенционный короткий алиас из примеров свода.
  @app_roots ~w(
    Core MyApp MyAppApp MyAppIngest MyAppTest MyAppWeb
    Ecto ExUnit Credo CredoChecks Logger Oban Cachex Phoenix Plug PromEx OpenApiSpex Sentry
    Consistency Design Readability Refactor Warning
    Application Enum Keyword Map Mix Process String
    Actor Agg Caches Cart Codec Config Context DAO Error Errors Es Event Helper InCodec Invoice Order
    OutCodec Outbox Params Prim Projection Projections Repo ReadRepo Response Result Schema Sc
    Specs Status Step Steps Store Transact Usecases User Version View Workers
  )
  @module_ref ~r/(?<![\w.])([A-Z][A-Za-z0-9]*)\.[A-Z][A-Za-z0-9]*/

  @first_release ~r/^[\s*_>-]*Первый релиз:/u
  @first_release_form ~r/^Первый релиз: (не состоялся|\d{4}-\d{2}-\d{2}, \d+\.\d+\.\d+)$/
  @first_release_rule "deps/core/docs/rules/app/00-index.md, «Первый релиз»"

  @spec run([String.t()]) :: :ok

  def run([]), do: check(:library)

  def run(["--consumer"]), do: check(:consumer)

  def run(argv) do
    IO.puts(:stderr, "rules-check: неизвестные аргументы #{inspect(argv)}")
    IO.puts(:stderr, "  elixir scripts/rules_lint.exs [--consumer]")
    System.halt(2)
  end

  # ---

  # В библиотеке ссылка `deps/core/…` разрешается отбрасыванием префикса: файлы обоих ярусов
  # лежат здесь же.
  defp check(:library) do
    files = rules(@dir)
    app_files = rules(@app_dir)

    if files == [], do: abort(["#{@dir}: файлов свода не найдено"], :library)
    if app_files == [], do: abort(["#{@app_dir}: файлов свода потребителя не найдено"], :library)

    known = MapSet.new(files, &Path.basename/1)
    app_known = MapSet.new(app_files, &Path.basename/1)
    tiers = [{@dep_dir, @dir}, {@dep_app_dir, @app_dir}]

    (Enum.flat_map(files, &(check_file(&1, known, tiers) ++ check_own_tier(&1, @dep_dir))) ++
       Enum.flat_map(app_files, &check_app_file(&1, app_known, tiers)) ++
       Enum.flat_map(files ++ app_files, &check_unchecked/1) ++
       check_map(files, @dir) ++
       check_map(app_files, @app_dir) ++
       check_skills(files, [@dir]) ++
       check_entry(files) ++ check_imports([@dir]) ++ check_delivery())
    |> report(length(files) + length(app_files), :library)
  end

  # У потребителя проверяется его собственный свод; ярусы приехали в `deps/core` и проверены
  # в библиотеке — от них нужна только разрешимость ссылок и доставка. Тема ярусов без локального
  # файла доставляется так же: скиллом и строкой карты с путём `deps/core/…`.
  defp check(:consumer) do
    files = rules(@dir)

    if files == [], do: abort(["#{@dir}: файлов свода не найдено"], :consumer)

    known = MapSet.new(files, &Path.basename/1)
    tiers = [{@dep_dir, @dep_dir}, {@dep_app_dir, @dep_app_dir}]
    themes = tier_themes(known)

    (Enum.flat_map(files, &check_file(&1, known, tiers)) ++
       check_map(files, @dir) ++
       check_skills(files, [@dir, @dep_dir, @dep_app_dir]) ++
       check_skills(themes, [@dep_dir, @dep_app_dir]) ++
       check_entry(files) ++
       check_entry_themes(themes) ++
       check_imports([@dep_dir, @dep_app_dir, @dir]) ++ check_first_release())
    |> report(length(files), :consumer)
  end

  defp rules(dir), do: Enum.sort(Path.wildcard(Path.join(dir, "[0-9][0-9]-*.md")))

  # Темы ярусов, у которых нет локального файла; индекс и соглашения доставляются иначе.
  defp tier_themes(known) do
    [@dep_dir, @dep_app_dir]
    |> Enum.flat_map(&rules/1)
    |> Enum.map(&Path.basename/1)
    |> Enum.reject(&(&1 in [@index, @always_on] or MapSet.member?(known, &1)))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp report([], count, _mode), do: IO.puts("rules-check: #{count} файлов, нарушений нет")

  defp report(errors, _count, mode), do: abort(errors, mode)

  defp abort(errors, mode) do
    Enum.each(errors, &IO.puts(:stderr, &1))
    IO.puts(:stderr, "\nrules-check: нарушений — #{length(errors)}; стандарт — #{standard(mode)}")
    System.halt(1)
  end

  defp standard(:library), do: "#{@dir}/#{@index}"
  defp standard(:consumer), do: "#{@dep_app_dir}/#{@index}"

  # ===== форма файла =====

  defp check_file(path, known, tiers) do
    lines = String.split(File.read!(path), "\n")
    marked = mark_fences(lines)

    check_fences(path, marked) ++
      check_h1(path, marked) ++
      check_header(path, marked) ++
      check_tail(path, marked) ++
      check_depth(path, marked) ++
      check_fence_lang(path, marked) ++
      check_length(path, marked) ++
      check_links(path, marked, known) ++
      check_adr_links(path, marked) ++
      check_verified(path, marked) ++
      check_bare_paths(path, marked) ++
      Enum.flat_map(tiers, fn {prefix, dir} -> check_tier_links(path, marked, prefix, dir) end) ++
      check_vague(path, marked)
  end

  # Ярус потребителя: та же форма плюс запрет имён конкретных приложений.
  defp check_app_file(path, known, tiers) do
    marked = mark_fences(String.split(File.read!(path), "\n"))

    check_file(path, known, tiers) ++ check_own_tier(path, @dep_app_dir) ++ check_app_names(path, marked)
  end

  # ---

  # В ярусе потребителя норма записывается плейсхолдерами: имя конкретного приложения
  # превращает её в пересказ чужого кода (`docs/rules/app/00-index.md`).
  defp check_app_names(path, marked) do
    for {no, line, _in_fence, _} <- marked,
        [_, root] <- Regex.scan(@module_ref, line),
        root not in @app_roots do
      err(path, no, "корень `#{root}` не плейсхолдер и не известная зависимость")
    end
  end

  # Каждой строке приписывается: номер, признак «внутри fenced-блока» и открывающий fence.
  defp mark_fences(lines) do
    {marked, _open} =
      lines
      |> Enum.with_index(1)
      |> Enum.map_reduce(nil, fn {line, no}, open ->
        case {open, Regex.run(~r/^(`{3,})(.*)$/, line)} do
          {nil, [_, ticks, info]} ->
            {{no, line, false, {:open, ticks, String.trim(info)}}, ticks}

          {ticks, [_, close, ""]} when byte_size(close) >= byte_size(ticks) ->
            {{no, line, true, nil}, nil}

          {nil, _} ->
            {{no, line, false, nil}, nil}

          {_ticks, _} ->
            {{no, line, true, nil}, open}
        end
      end)

    marked
  end

  # Разметка выше видит только fence с начала строки; сломанный блок ловится по сырым строкам:
  # fence под отступом (в пункте списка) тоже открывает блок, а тройной backtick в конце строки
  # с кодом его не закрывает.
  defp check_fences(path, marked) do
    fences = for {no, line, _, _} <- marked, Regex.match?(@fence, line), do: no

    unclosed =
      if rem(length(fences), 2) == 1,
        do: [err(path, List.last(fences), "fence-строк нечётное число — блок не закрыт")],
        else: []

    unclosed ++
      for {no, line, _, _} <- marked, Regex.match?(@fence_after_code, line) do
        err(path, no, "``` в конце строки с текстом блок не закрывает — fence отдельной строкой")
      end
  end

  defp check_h1(path, marked) do
    heads = for {no, line, false, _} <- marked, String.starts_with?(line, "# "), do: no
    first = Enum.find(marked, fn {_, line, _, _} -> String.trim(line) != "" end)

    cond do
      heads == [] -> [err(path, 1, "нет заголовка H1")]
      length(heads) > 1 -> [err(path, Enum.at(heads, 1), "H1 больше одного")]
      first && elem(first, 0) != hd(heads) -> [err(path, 1, "H1 не первая строка файла")]
      true -> []
    end
  end

  defp check_header(path, marked) do
    keys =
      marked
      |> Enum.take_while(fn {_, line, in_fence, _} ->
        in_fence or not String.starts_with?(line, "## ")
      end)
      |> Enum.filter(fn {_, line, in_fence, _} ->
        not in_fence and String.starts_with?(line, "- **")
      end)
      |> Enum.map(fn {_, line, _, _} ->
        Enum.at(Regex.run(~r/^- (\*\*[^*]+\*\*)/, line), 1)
      end)

    if keys == @header_keys,
      do: [],
      else: [
        err(
          path,
          2,
          "шапка: ожидаются пункты #{Enum.join(@header_keys, ", ")}, найдено: #{inspect(keys)}"
        )
      ]
  end

  defp check_tail(path, marked) do
    h2 =
      for {no, line, false, _} <- marked,
          String.starts_with?(line, "## "),
          do: {no, String.trim(line)}

    case List.last(h2) do
      {_, @tail} -> []
      {no, other} -> [err(path, no, "последний H2 — «#{other}», ожидается «#{@tail}»")]
      nil -> [err(path, 1, "нет секции «#{@tail}»")]
    end
  end

  defp check_depth(path, marked) do
    for {no, line, false, _} <- marked, Regex.match?(~r/^\#{4,} /, line) do
      err(path, no, "заголовок глубже H3")
    end
  end

  defp check_fence_lang(path, marked) do
    for {no, _line, _, {:open, _ticks, info}} <- marked, info == "" do
      err(path, no, "fenced-блок без языка")
    end
  end

  defp check_length(path, marked) do
    for {no, line, false, nil} <- marked,
        String.length(line) > @max_len,
        not String.starts_with?(String.trim_leading(line), "|"),
        String.contains?(String.trim(line), " ") do
      err(path, no, "строка #{String.length(line)} символов > #{@max_len}")
    end
  end

  defp check_vague(path, marked) do
    for {no, line, false, _} <- marked,
        Enum.any?(@vague, &Regex.match?(&1, line)),
        not Regex.match?(@modality, line) do
      err(path, no, "расплывчатая формулировка без MUST / SHOULD / MAY")
    end
  end

  # Строка `Проверяется:` стоит только у существующей проверки; отсутствие не проговаривается.
  # Норма из стандарта библиотеки: она действует на оба яруса, а локальный свод потребителя
  # (режим `--consumer`) проверяется по `app/00-index.md`, где её нет.
  defp check_unchecked(path) do
    for {no, line, false, _} <- mark_fences(String.split(File.read!(path), "\n")),
        [phrase | _] <- [Enum.find_value(@unchecked, &Regex.run(&1, line))] do
      err(path, no, "отсутствие проверки проговорено: «#{phrase}» (#{@dir}/#{@index}, «Оформление»)")
    end
  end

  # ===== живые проверки =====

  # Ссылка на ADR не ведёт в пустоту: номер разрешается в `docs/adr/NNNN-*.md`, путь — в файл.
  # У потребителя ADR библиотеки приезжают в `deps/core/docs/adr`.
  defp check_adr_links(path, marked) do
    dirs = adr_dirs()

    if dirs == [] do
      []
    else
      numbers = adr_numbers(dirs)

      for {no, line, false, _} <- marked,
          message <- adr_errors(line, dirs, numbers) do
        err(path, no, message)
      end
    end
  end

  defp adr_dirs do
    [@adr_dir, @dep_adr_dir] |> Enum.filter(&File.dir?/1)
  end

  defp adr_numbers(dirs) do
    for dir <- dirs,
        file <- Path.wildcard(Path.join(dir, "[0-9][0-9][0-9][0-9]-*.md")),
        into: MapSet.new(),
        do: String.slice(Path.basename(file), 0, 4)
  end

  defp adr_errors(line, dirs, numbers) do
    missing_numbers =
      for [_, number] <- Regex.scan(@adr_number, line),
          not MapSet.member?(numbers, number) do
        "ссылка ADR-#{number} не резолвится в #{@adr_dir}/"
      end

    missing_paths =
      for [_, target] <- Regex.scan(@adr_path, line),
          not adr_path_exists?(target, dirs) do
        "ссылка `#{target}` не резолвится в #{@adr_dir}/"
      end

    Enum.uniq(missing_numbers ++ missing_paths)
  end

  defp adr_path_exists?(target, dirs) do
    Enum.any?(dep_paths(target), fn path ->
      File.exists?(path) and
        Enum.any?(dirs, &String.starts_with?(Path.expand(path), Path.expand(&1) <> "/"))
    end)
  end

  # `Проверяется:` называет существующую проверку: цель `Makefile` и файл теста. Формы взяты
  # из находок аудита — `make X` и путь `test/…/*.exs` (в том числе после `mix test`).
  defp check_verified(path, marked) do
    marked
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {{_no, line, false, _}, index} ->
        if String.contains?(line, "Проверяется") do
          {no, text} = verified_block(marked, index)
          verified_errors(path, no, text)
        else
          []
        end

      _ ->
        []
    end)
  end

  defp verified_block(marked, index) do
    [first | rest] = Enum.drop(marked, index)
    lines = Enum.take_while(rest, &verified_continuation?/1)
    {elem(first, 0), Enum.map_join([first | lines], " ", &elem(&1, 1))}
  end

  defp verified_continuation?({_, _, true, _}), do: false
  defp verified_continuation?({_, _, false, {:open, _, _}}), do: false

  defp verified_continuation?({_, line, false, _}) do
    String.trim(line) != "" and
      not Regex.match?(~r/^\s*(#|[-*+] |\d+\. |\|)/, line) and
      not String.contains?(line, "Проверяется")
  end

  defp verified_errors(path, no, text) do
    make_errors(path, no, text) ++ test_errors(path, no, text)
  end

  defp make_errors(path, no, text) do
    case make_targets() do
      nil ->
        []

      targets ->
        for [_, target] <- Regex.scan(@make_target, text),
            not MapSet.member?(targets, target) do
          err(path, no, "`make #{target}`: цели нет в #{@makefile}")
        end
    end
  end

  defp make_targets do
    case File.read(@makefile) do
      {:ok, content} ->
        ~r/^([A-Za-z0-9][A-Za-z0-9_.-]*):/m
        |> Regex.scan(content)
        |> Enum.map(&Enum.at(&1, 1))
        |> MapSet.new()

      {:error, _} ->
        nil
    end
  end

  defp test_errors(path, no, text) do
    paths =
      (Regex.scan(@test_path, text) ++ Regex.scan(@mix_test, text))
      |> Enum.map(&Enum.at(&1, 1))
      |> Enum.reject(&String.starts_with?(&1, "-"))
      |> Enum.uniq()
      |> Enum.filter(&test_path_checked?(path, &1))

    for target <- paths, not test_path_exists?(target) do
      err(path, no, "`#{target}` не резолвится в файл")
    end
  end

  # В app-ярусе путь к тесту приложения — не библиотечный файл; проверяется только `deps/core/…`.
  defp test_path_checked?(path, target) do
    not String.starts_with?(path, @app_dir <> "/") or String.starts_with?(target, "deps/core/")
  end

  defp test_path_exists?(target) do
    target
    |> dep_paths()
    |> Enum.any?(&File.exists?/1)
  end

  defp dep_paths(target), do: Enum.uniq([target, String.replace_prefix(target, "deps/core/", "")])

  # ===== адресация ссылок =====

  # Именем файла адресуется сосед по своему ярусу; имя без файла — оборванная ссылка.
  defp check_links(path, marked, known) do
    for {no, line, false, _} <- marked,
        [_, target] <- Regex.scan(@link, line),
        not MapSet.member?(known, target) do
      err(path, no, "ссылка `#{target}` не резолвится рядом — сосед по ярусу?")
    end
  end

  # Путь без префикса у потребителя ведёт в его локальный свод, то есть в файл соседнего
  # яруса с тем же именем; отличить это от опечатки нельзя ни читателю, ни проверке.
  defp check_bare_paths(path, marked) do
    for {no, line, false, _} <- marked, [_, target] <- Regex.scan(@bare_path, line) do
      err(path, no, "путь `#{target}` без префикса `deps/core/`: у потребителя это другой ярус")
    end
  end

  # Соседний ярус адресуется путём от корня потребителя. Файлы яруса ищутся в `dir`: в
  # библиотеке это её же каталог, у потребителя — приехавшая зависимость (нет — не проверяем).
  defp check_tier_links(path, marked, prefix, dir) do
    case dir_files(dir) do
      nil ->
        []

      tier ->
        for {no, line, false, _} <- marked,
            [_, target] <- Regex.scan(tier_link(prefix), line),
            not MapSet.member?(tier, target) do
          err(path, no, "в #{dir} нет `#{target}` — свод обновился?")
        end
    end
  end

  # В библиотеке свой ярус адресуется коротким именем: префиксный путь на него у потребителя
  # ведёт туда же, но читается как ссылка на соседний ярус. Пример записи ссылки в `` `…` `` —
  # не ссылка.
  defp check_own_tier(path, prefix) do
    for {no, line, false, _} <- mark_fences(String.split(File.read!(path), "\n")),
        [_, target] <- Regex.scan(tier_link(prefix), Regex.replace(@example_span, line, "")) do
      err(path, no, "`#{prefix}/#{target}` — ссылка на свой ярус коротким именем: `#{target}`")
    end
  end

  defp tier_link(prefix), do: Regex.compile!("`#{Regex.escape(prefix)}/(\\d\\d-[a-z0-9-]+\\.md)`")

  # ===== карты и доставка =====

  # Карта свода в `00-index.md` и набор файлов совпадают в обе стороны.
  defp check_map(files, dir) do
    index = Path.join(dir, @index)

    case File.read(index) do
      {:ok, content} -> compare_map(files, index, content)
      {:error, _} -> [err(index, 1, "нет индекса свода: в нём карта файлов и ссылки на стандарты")]
    end
  end

  # Строка карты — строка таблицы, начинающаяся с имени файла свода.
  defp compare_map(files, index, content) do
    listed =
      ~r/^\| `(\d\d-[a-z0-9-]+\.md)`/m
      |> Regex.scan(content)
      |> Enum.map(&Enum.at(&1, 1))

    actual = Enum.reject(Enum.map(files, &Path.basename/1), &(&1 == @index))

    missing =
      for f <- actual, f not in listed, do: err(index, 1, "файл `#{f}` отсутствует в карте свода")

    extra =
      for f <- listed,
          f not in actual,
          do: err(index, 1, "карта свода ссылается на несуществующий `#{f}`")

    missing ++ Enum.uniq(extra)
  end

  # У каждого свода, кроме индекса и всегда-загруженных соглашений, есть skill-указатель;
  # у потребителя его тело ведёт на все файлы темы, а не только на локальный.
  defp check_skills(files, dirs) do
    files
    |> Enum.map(&Path.basename/1)
    |> Enum.reject(&(&1 in [@index, @always_on]))
    |> Enum.flat_map(&check_skill(&1, dirs))
  end

  # Карта в точке входа (`AGENTS.md`) и набор файлов совпадают.
  # Пути в `deps/core` из карты вычёркиваются: они адресуют ярусы, а не локальный свод.
  defp check_entry(files) do
    content = String.replace(File.read!(@entry), ~r/deps\/core\/\S+/, "")
    actual = Enum.map(files, &Path.basename/1)

    listed =
      Enum.map(Regex.scan(~r/#{@dir}\/(\d\d-[a-z0-9-]+\.md)/, content), &Enum.at(&1, 1))

    missing =
      for f <- actual, f not in listed, do: err(@entry, 1, "свод `#{f}` отсутствует в карте")

    extra =
      for f <- listed,
          f not in actual,
          do: err(@entry, 1, "карта ссылается на несуществующий `#{f}`")

    missing ++ Enum.uniq(extra)
  end

  # Тема без локального файла стоит в карте строкой таблицы с путём в ярус.
  defp check_entry_themes(themes) do
    rows = Enum.filter(String.split(File.read!(@entry), "\n"), &String.starts_with?(&1, "|"))

    for file <- themes,
        not Enum.any?(rows, &Regex.match?(~r/`#{@dep_dir}\/(app\/)?#{Regex.escape(file)}`/, &1)) do
      err(@entry, 1, "тема `#{file}` без локального файла отсутствует в карте: нужен путь `deps/core/…`")
    end
  end

  # У соглашений скилла нет ни на одном ярусе — они доставляются импортом в точку входа
  # (`docs/rules/app/00-index.md`, «Файл без скилла»).
  defp check_imports(dirs) do
    content = File.read!(@entry)

    for dir <- dirs,
        File.exists?(Path.join(dir, @always_on)),
        not String.contains?(content, "@#{dir}/#{@always_on}") do
      err(@entry, 1, "нет импорта `@#{dir}/#{@always_on}`: файл без скилла не попадёт в контекст")
    end
  end

  # ===== нейтральная доставка =====

  # Вход один — `AGENTS.md`, скиллы — `.agents/skills`; файлы инструкций конкретного инструмента
  # запрещены, `.claude/skills` допустим только симлинком на канон (ADR-0106). Проверка — только
  # в библиотеке: у потребителя агентские файлы свои, их состав свод не нормирует.
  defp check_delivery do
    forbidden_files() ++ check_skills_dir() ++ check_shim()
  end

  # `lstat` видит и битый симлинк: имя занято, значит вход существует.
  defp forbidden_files do
    files = for path <- @forbidden, exists?(path), do: forbidden_error(path)

    files ++
      for path <- Path.wildcard(@cursor_rules), do: forbidden_error(path)
  end

  defp forbidden_error(path) do
    err(
      path,
      1,
      "вендор-специфичный файл инструкций запрещён: единственный вход — `#{@entry}` (ADR-0106)"
    )
  end

  defp exists?(path), do: match?({:ok, _}, File.lstat(path))

  defp check_skills_dir do
    if File.dir?(@skills_dir) do
      []
    else
      [err(@skills_dir, 1, "нет каталога скиллов — канон доставки (ADR-0106)")]
    end
  end

  # Симлинк сравнивается по разрешённому пути: `../.agents/skills` и `.agents/skills` — один
  # каталог. Реальный каталог на этом месте — второй источник скиллов, а не шим.
  defp check_shim do
    case File.lstat(@shim) do
      {:ok, %File.Stat{type: :symlink}} -> check_shim_target()
      {:ok, _} -> [err(@shim, 1, "должен быть симлинком на `#{@skills_dir}`, а не каталогом")]
      {:error, _} -> [err(@shim, 1, "нет симлинка на `#{@skills_dir}`")]
    end
  end

  defp check_shim_target do
    target = File.read_link!(@shim)
    resolved = Path.expand(target, Path.dirname(@shim))

    if resolved == Path.expand(@skills_dir) do
      []
    else
      [err(@shim, 1, "симлинк ведёт на `#{target}`, ожидается `#{@skills_dir}`")]
    end
  end

  # ---

  defp check_skill(file, dirs) do
    name = String.replace_suffix(String.replace(file, ~r/^\d\d-/, ""), ".md", "")
    path = Path.join([@skills_dir, name, "SKILL.md"])

    if File.exists?(path) do
      content = File.read!(path)

      ([
         {Regex.match?(~r/^name: #{name}$/m, content), "frontmatter `name:` не равен `#{name}`"},
         {Regex.match?(~r/^description: ".{80,}"$/m, content), "нет содержательного `description:`"}
       ] ++ skill_tiers(content, file, dirs))
      |> Enum.reject(&elem(&1, 0))
      |> Enum.map(&err(path, 1, elem(&1, 1)))
    else
      [err(path, 1, "нет skill-указателя на `#{file}` (имя скилла — `#{name}`)")]
    end
  end

  # Каталог требуется, только если он получен и файл этой темы в нём есть.
  defp skill_tiers(content, file, dirs) do
    for dir <- dirs, tier_has?(dir, file) do
      {String.contains?(content, "`#{dir}/#{file}`"), "тело не ссылается на `#{dir}/#{file}`"}
    end
  end

  defp tier_has?(dir, file) do
    case dir_files(dir) do
      nil -> false
      tier -> MapSet.member?(tier, file)
    end
  end

  # ===== первый релиз =====

  # Строка состояния задаёт силу норм совместимости: без неё они действуют, и забытая строка
  # видна только ревью. Проверяется одна строка в одной из двух форм; блок кода — пример, а не
  # состояние, а строка в разметке (`**Первый релиз:**`) — та же строка не по форме.
  defp check_first_release do
    path = Path.join(@dir, @index)

    case File.read(path) do
      {:ok, content} -> first_release_errors(path, release_lines(content))
      {:error, _} -> []
    end
  end

  defp release_lines(content) do
    for {no, line, false, _open} <- mark_fences(String.split(content, "\n")),
        Regex.match?(@first_release, line),
        do: {line, no}
  end

  defp first_release_errors(path, []),
    do: [err(path, 1, "нет строки «Первый релиз: …» — нормы совместимости действуют (#{@first_release_rule})")]

  defp first_release_errors(path, [first | rest]) do
    form_errors =
      for {line, n} <- [first | rest],
          not Regex.match?(@first_release_form, line),
          do: err(path, n, "строка «Первый релиз» не по форме «не состоялся» или «ГГГГ-ММ-ДД, X.Y.Z»")

    form_errors ++ for({_line, n} <- rest, do: err(path, n, "вторая строка «Первый релиз»: состояние одно"))
  end

  # ===== общее =====

  defp dir_files(dir) do
    case File.ls(dir) do
      {:ok, files} -> MapSet.new(files)
      {:error, _} -> nil
    end
  end

  defp err(path, line, message), do: "#{path}:#{line}: #{message}"
end

RulesLint.run(System.argv())
