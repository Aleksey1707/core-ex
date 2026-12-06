# Проверка правки яруса потребителя в staged-наборе: `docs/rules/app/**` без `CHANGELOG.md`
# в том же коммите нарушает норму яруса (`docs/rules/app/00-index.md`, «Как добавлять правило»).
# `rules_lint` diff не видит, поэтому проверка живёт в pre-commit хуке.
#
#   elixir scripts/changelog_lint.exs

defmodule ChangelogLint do
  @moduledoc false

  @app_prefix "docs/rules/app/"
  @changelog "CHANGELOG.md"

  @spec run() :: :ok

  def run do
    case staged_files() do
      {:ok, files} ->
        case check(files) do
          :ok ->
            :ok

          {:error, app_files} ->
            IO.puts(
              :stderr,
              "changelog-lint: правка яруса потребителя без записи в #{@changelog}:\n" <>
                Enum.map_join(app_files, "\n", &"  #{&1}") <>
                "\n  добавьте пункт в «Не выпущено» и застейджите #{@changelog}."
            )

            System.halt(1)
        end

      {:error, message} ->
        IO.puts(:stderr, "changelog-lint: #{message}")
        System.halt(2)
    end
  end

  @spec check([String.t()]) :: :ok | {:error, [String.t()]}
  def check(staged) do
    app_files = Enum.filter(staged, &String.starts_with?(&1, @app_prefix))

    cond do
      app_files == [] -> :ok
      @changelog in staged -> :ok
      true -> {:error, app_files}
    end
  end

  defp staged_files do
    # credo:disable-for-next-line Credo.Check.Warning.LeakyEnvironment
    case System.cmd("git", ["diff", "--cached", "--name-only"], stderr_to_stdout: true) do
      {output, 0} ->
        files =
          output
          |> String.split("\n", trim: true)
          |> Enum.map(&String.trim/1)

        {:ok, files}

      {output, code} ->
        {:error, "git diff --cached завершился с кодом #{code}: #{String.trim(output)}"}
    end
  end
end

ChangelogLint.run()
