defmodule ChangelogLintTest do
  use ExUnit.Case,
    async: true

  @moduletag :tmp_dir

  @script Path.expand("../../scripts/changelog_lint.exs", __DIR__)

  describe "staged-файлы" do
    test "app-файл без CHANGELOG — код 1 и понятное сообщение", %{tmp_dir: dir} do
      repo(dir)
      stage(dir, "docs/rules/app/15-web-api.md")

      assert {out, 1} = lint(dir)
      assert out =~ "правка яруса потребителя без записи в CHANGELOG.md"
      assert out =~ "docs/rules/app/15-web-api.md"
    end

    test "app-файл вместе с CHANGELOG — код 0", %{tmp_dir: dir} do
      repo(dir)
      stage(dir, "docs/rules/app/15-web-api.md")
      stage(dir, "CHANGELOG.md")

      assert {out, 0} = lint(dir)
      refute out =~ "без записи"
    end

    test "только основной ярус — код 0", %{tmp_dir: dir} do
      repo(dir)
      stage(dir, "docs/rules/15-web-api.md")

      assert {out, 0} = lint(dir)
      refute out =~ "без записи"
    end

    test "CHANGELOG staged без app-файла — код 0", %{tmp_dir: dir} do
      repo(dir)
      stage(dir, "CHANGELOG.md")

      assert {out, 0} = lint(dir)
      refute out =~ "без записи"
    end
  end

  # `bare_env/0` обязателен и здесь: `GIT_INDEX_FILE` из pre-commit направил бы `git add`
  # вложенного репозитория в индекс рабочей копии библиотеки.
  defp repo(dir) do
    # credo:disable-for-next-line Credo.Check.Warning.LeakyEnvironment
    {out, code} = System.cmd("git", ["init", "-q"], cd: dir, env: bare_env(), stderr_to_stdout: true)
    assert code == 0, out
  end

  defp stage(dir, path) do
    write(dir, path, "изменение\n")

    # credo:disable-for-next-line Credo.Check.Warning.LeakyEnvironment
    {out, code} = System.cmd("git", ["add", "--", path], cd: dir, env: bare_env(), stderr_to_stdout: true)

    assert code == 0, out
  end

  defp lint(dir), do: System.cmd("elixir", [@script], cd: dir, env: bare_env(), stderr_to_stdout: true)

  defp write(dir, path, content) do
    full = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, content)
  end

  defp bare_env do
    for {name, _value} <- System.get_env(), name not in ~w(PATH HOME LANG LC_ALL LC_CTYPE), into: %{}, do: {name, nil}
  end
end
