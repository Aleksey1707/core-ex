defmodule RulesLintTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  @script Path.expand("../../scripts/rules_lint.exs", __DIR__)
  @root Path.expand("../..", __DIR__)

  describe "--consumer: строка «Первый релиз» локального индекса" do
    test "строки нет — нарушение со ссылкой на норму", %{tmp_dir: dir} do
      consumer(dir, "# Свод\n")

      assert {out, 1} = lint(dir)
      assert out =~ "docs/rules/00-index.md:1: нет строки «Первый релиз: …»"
    end

    test "обе формы приняты", %{tmp_dir: dir} do
      for line <- ["Первый релиз: не состоялся", "Первый релиз: 2026-11-02, 0.1.0"] do
        consumer(dir, "# Свод\n\n#{line}\n")

        {out, _code} = lint(dir)
        refute out =~ "Первый релиз"
      end
    end

    test "строка не по форме — нарушение с номером строки", %{tmp_dir: dir} do
      consumer(dir, "# Свод\n\nПервый релиз: в ноябре\n")

      assert {out, 1} = lint(dir)
      assert out =~ "docs/rules/00-index.md:3: строка «Первый релиз» не по форме"
    end

    test "строки внутри блока кода не считаются: пример формы из нормы", %{tmp_dir: dir} do
      consumer(dir, """
      Первый релиз: не состоялся

      ```markdown
      Первый релиз: не состоялся
      Первый релиз: 2026-11-02, 0.1.0
      ```
      """)

      {out, _code} = lint(dir)
      refute out =~ "Первый релиз"
    end

    test "строка в разметке — не по форме, а не «нет строки»", %{tmp_dir: dir} do
      consumer(dir, "# Свод\n\n**Первый релиз:** не состоялся\n")

      assert {out, 1} = lint(dir)
      assert out =~ "docs/rules/00-index.md:3: строка «Первый релиз» не по форме"
      refute out =~ "нет строки"
    end

    test "две строки — нарушение", %{tmp_dir: dir} do
      consumer(dir, "Первый релиз: не состоялся\nПервый релиз: 2026-11-02, 0.1.0\n")

      assert {out, 1} = lint(dir)
      assert out =~ "docs/rules/00-index.md:2: вторая строка «Первый релиз»"
    end
  end

  describe "библиотека: проговорённое отсутствие проверки" do
    test "фраза об отсутствии проверки в обоих ярусах — нарушение с номером строки", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Опечатку в ключе сборка не ловит.")
      append(dir, "docs/rules/12-errors.md", "Сборка этого не ловит.")
      append(dir, "docs/rules/19-testing.md", "Доступ — `KeyError`, сборка его не ловит.")
      append(dir, "docs/rules/app/19-testing.md", "Раскладку линтер дерево `test/` не проверяет.")

      assert {out, 1} = lint_library(dir)
      assert out =~ ~r/docs\/rules\/13-repos\.md:\d+: отсутствие проверки проговорено: «сборка не ловит»/
      assert out =~ ~r/docs\/rules\/12-errors\.md:\d+: отсутствие проверки проговорено: «Сборка этого не ловит»/
      assert out =~ ~r/docs\/rules\/19-testing\.md:\d+: отсутствие проверки проговорено: «сборка его не ловит»/
      assert out =~ ~r/docs\/rules\/app\/19-testing\.md:\d+: отсутствие проверки проговорено: «линтер/
    end

    test "поведение кода и пример в блоке кода — без нарушений", %{tmp_dir: dir} do
      library(dir)

      append(dir, "docs/rules/13-repos.md", """
      `page_stream` доступ не проверяет, а round-trip не ловит сдвиг нумерации.

      ```elixir
      # плохо — сборка не ловит
      ```
      """)

      assert {out, 0} = lint_library(dir)
      refute out =~ "отсутствие проверки"
    end
  end

  describe "библиотека: ссылки на ADR" do
    test "существующие номер и путь в обоих ярусах — без нарушений", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Решение — ADR-0006.")

      append(
        dir,
        "docs/rules/app/13-repos.md",
        "Решение — `deps/core/docs/adr/0006-repo-impl-resolved-by-convention.md`."
      )

      assert {out, 0} = lint_library(dir)
      refute out =~ "docs/adr/"
    end

    test "номер не резолвится в `docs/adr` — нарушение с номером строки", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Решение — ADR-9999.")

      assert {out, 1} = lint_library(dir)
      assert out =~ ~r/docs\/rules\/13-repos\.md:\d+: ссылка ADR-9999 не резолвится в docs\/adr\//
    end

    test "путь `docs/adr/…` в app-ярусе не резолвится — нарушение", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/app/13-repos.md", "Решение — `docs/adr/9999-missing.md`.")

      assert {out, 1} = lint_library(dir)
      assert out =~ ~r/docs\/rules\/app\/13-repos\.md:\d+: ссылка `docs\/adr\/9999-missing\.md`/
    end
  end

  describe "библиотека: проверка, названная в `Проверяется:`" do
    test "цель Makefile и файл теста существуют — без нарушений", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Проверяется: `make rules-check`.")
      append(dir, "docs/rules/13-repos.md", "Проверяется: `mix test test/core/clock_test.exs`.")
      append(dir, "docs/rules/app/13-repos.md", "Проверяется: `deps/core/test/core/clock_test.exs`.")

      assert {out, 0} = lint_library(dir)
      refute out =~ "цели нет в Makefile"
      refute out =~ "не резолвится в файл"
    end

    test "цели Makefile нет — нарушение с номером строки", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Проверяется: `make no-such-target`.")

      assert {out, 1} = lint_library(dir)
      assert out =~ ~r/docs\/rules\/13-repos\.md:\d+: `make no-such-target`: цели нет в Makefile/
    end

    test "файла теста нет — нарушение с номером строки", %{tmp_dir: dir} do
      library(dir)
      append(dir, "docs/rules/13-repos.md", "Проверяется: `mix test test/core/no_such_test.exs`.")
      append(dir, "docs/rules/app/13-repos.md", "Проверяется: `deps/core/test/core/no_such_test.exs`.")

      assert {out, 1} = lint_library(dir)
      assert out =~ ~r/docs\/rules\/13-repos\.md:\d+: `test\/core\/no_such_test\.exs` не резолвится в файл/

      assert out =~
               ~r/docs\/rules\/app\/13-repos\.md:\d+: `deps\/core\/test\/core\/no_such_test\.exs` не резолвится/
    end
  end

  describe "библиотека: нейтральная доставка" do
    test "положительная фикстура проходит", %{tmp_dir: dir} do
      library(dir)

      assert {out, 0} = lint_library(dir)
      assert out =~ "нарушений нет"
    end

    for path <- ~w(
      CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md .cursorrules
      .github/copilot-instructions.md GEMINI.md .windsurfrules .clinerules
    ) do
      test "запрещённый файл #{path}", %{tmp_dir: dir} do
        library(dir)
        write(dir, unquote(path), "инструкции\n")

        assert {out, 1} = lint_library(dir)
        assert out =~ "#{unquote(path)}:1: вендор-специфичный файл"
      end
    end

    test "битый симлинк на месте запрещённого файла — нарушение", %{tmp_dir: dir} do
      library(dir)
      File.ln_s!("нет-такого-файла", Path.join(dir, "CLAUDE.md"))

      assert {out, 1} = lint_library(dir)
      assert out =~ "CLAUDE.md:1: вендор-специфичный файл"
    end

    test "файл правил редактора `.cursor/rules/*.mdc` — нарушение", %{tmp_dir: dir} do
      library(dir)
      write(dir, ".cursor/rules/style.mdc", "---\n")

      assert {out, 1} = lint_library(dir)
      assert out =~ ".cursor/rules/style.mdc:1: вендор-специфичный файл"
    end

    test "реальный каталог `.claude/skills` вместо симлинка — нарушение", %{tmp_dir: dir} do
      library(dir)
      shim = Path.join(dir, ".claude/skills")
      File.rm!(shim)
      File.mkdir_p!(shim)

      assert {out, 1} = lint_library(dir)
      assert out =~ ".claude/skills:1: должен быть симлинком на `.agents/skills`"
    end

    test "нет `.claude/skills` — нарушение", %{tmp_dir: dir} do
      library(dir)
      File.rm!(Path.join(dir, ".claude/skills"))

      assert {out, 1} = lint_library(dir)
      assert out =~ ".claude/skills:1: нет симлинка на `.agents/skills`"
    end

    test "симлинк `.claude/skills` ведёт не туда — нарушение", %{tmp_dir: dir} do
      library(dir)
      shim = Path.join(dir, ".claude/skills")
      File.rm!(shim)
      File.ln_s!("../docs", shim)

      assert {out, 1} = lint_library(dir)
      assert out =~ ".claude/skills:1: симлинк ведёт на `../docs`"
    end

    test "нет канона `.agents/skills` — нарушение", %{tmp_dir: dir} do
      library(dir)
      File.rm_rf!(Path.join(dir, ".agents"))

      assert {out, 1} = lint_library(dir)
      assert out =~ ".agents/skills:1: нет каталога скиллов"
    end
  end

  describe "--consumer: агентские файлы потребителя" do
    test "проверки нейтральности не применяются", %{tmp_dir: dir} do
      consumer(dir, "# Свод\n")
      write(dir, "CLAUDE.md", "инструкции\n")
      write(dir, ".cursorrules", "инструкции\n")
      write(dir, ".cursor/rules/style.mdc", "---\n")

      {out, _code} = lint(dir)
      refute out =~ "вендор-специфичный файл"
      refute out =~ ".claude/skills"
      refute out =~ ".agents/skills:1"
    end
  end

  defp library(dir) do
    for path <- ~w(docs/rules docs/adr .agents/skills AGENTS.md Makefile) do
      File.mkdir_p!(Path.dirname(Path.join(dir, path)))
      File.cp_r!(Path.join(@root, path), Path.join(dir, path))
    end

    File.mkdir_p!(Path.join(dir, ".claude"))
    File.ln_s!("../.agents/skills", Path.join(dir, ".claude/skills"))
    File.ln_s!(Path.join(@root, "test"), Path.join(dir, "test"))
  end

  defp append(dir, path, text) do
    full = Path.join(dir, path)
    [head, tail] = String.split(File.read!(full), "\n## Связанные правила", parts: 2)
    File.write!(full, head <> "\n" <> text <> "\n\n## Связанные правила" <> tail)
  end

  defp lint_library(dir), do: System.cmd("elixir", [@script], cd: dir, env: bare_env(), stderr_to_stdout: true)

  defp consumer(dir, index) do
    write(dir, "docs/rules/00-index.md", index)
    write(dir, "AGENTS.md", "# Агенты\n")
    File.mkdir_p!(Path.join(dir, "deps"))
    link = Path.join(dir, "deps/core")
    File.rm(link)
    File.ln_s(@root, link)
    on_exit(fn -> File.rm(link) end)
  end

  defp write(dir, path, content) do
    full = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, content)
  end

  defp lint(dir), do: System.cmd("elixir", [@script, "--consumer"], cd: dir, env: bare_env(), stderr_to_stdout: true)

  defp bare_env do
    for {name, _value} <- System.get_env(), name not in ~w(PATH HOME LANG LC_ALL LC_CTYPE), into: %{}, do: {name, nil}
  end
end
