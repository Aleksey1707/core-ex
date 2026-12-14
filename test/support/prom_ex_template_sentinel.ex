defmodule Core.PromExTemplateSentinel do
  @moduledoc """
  Сторож шаблонов `:prom_ex` (ADR-0116): SHA-256 upstream-шаблонов `deps/prom_ex/priv`, из которых
  собираются штатные дашборды, зафиксированы по имени файла.

  Обновление `:prom_ex` не меняет штатные дашборды молча: расхождение роняет тест с перечнем
  изменившихся шаблонов и командой сравнения версий. Новые суммы — отдельное действие, а не
  побочный эффект переменной окружения: изменения upstream переносятся в дашборды библиотеки
  осознанным коммитом, и `snippet/0` печатает литерал `@sums` для того же коммита.
  """

  @version "1.12.0"

  @sums %{
    "application.json.eex" => "a2563e5aaf9ac96634f6c90a8007eeb1b98de1a83104dd3a2dc74542707d69ea",
    "beam.json.eex" => "8536561461a80f677fd05e2af1829666bc2c47f5d8f1369c690226869bc52576",
    "phoenix.json.eex" => "01c20d28b5dd0dac1c5d3488b69caebd0f24d9439084a4d585e8842413ae34f4",
    "ecto.json.eex" => "72d2306508445d4ccbf5db39586a1f422b44af48862c57bb54acd0b644fc126d",
    "oban.json.eex" => "afc931c68444f306d3e7e6105629cef99ecb24f5877340dac2399e0c3ed7abe9"
  }

  # ===== данные =====

  @doc "Версия `:prom_ex`, на которой сверены суммы."
  @spec version() :: String.t()

  def version, do: @version

  @doc "Зафиксированные SHA-256 шаблонов по имени файла."
  @spec sums() :: %{optional(String.t()) => String.t()}

  def sums, do: @sums

  @doc "Каталог upstream-шаблонов установленного `:prom_ex`."
  @spec template_dir() :: Path.t()

  def template_dir, do: Application.app_dir(:prom_ex, "priv")

  # ===== проверка =====

  @doc "Имена шаблонов каталога `dir`, содержимое которых разошлось с зафиксированным."
  @spec changed(Path.t()) :: [String.t()]

  def changed(dir \\ template_dir()) do
    @sums
    |> Map.keys()
    |> Enum.sort()
    |> Enum.filter(&(sum_or_nil(dir, &1) != Map.fetch!(@sums, &1)))
  end

  @doc """
  `changed/1`, падающий с перечнем изменившихся шаблонов и командой сравнения версий `:prom_ex`.
  """
  @spec assert_unchanged!(Path.t()) :: :ok

  def assert_unchanged!(dir \\ template_dir()) do
    case changed(dir) do
      [] -> :ok
      names -> raise ExUnit.AssertionError, message: failure_message(names, dir)
    end
  end

  # ---

  defp failure_message(names, dir) do
    details =
      Enum.map_join(names, "\n", fn name ->
        case sum_or_nil(dir, name) do
          nil -> "  #{name}: файл не найден, ожидалась #{Map.fetch!(@sums, name)}"
          actual -> "  #{name}: ожидалась #{Map.fetch!(@sums, name)}, получена #{actual}"
        end
      end)

    """
    Шаблоны :prom_ex разошлись с зафиксированными суммами:
      сверено на версии #{@version}, установлена #{installed_version()}
    #{details}

    Изменения upstream не принимаются молча (ADR-0116): перенесите их в штатные дашборды
    библиотеки, затем отдельным коммитом обновите @version и @sums — литерал печатает:
      MIX_ENV=test mix run --no-start -e 'IO.puts(Core.PromExTemplateSentinel.snippet())'
    Сравнить шаблоны версий :prom_ex:
      mix hex.package fetch prom_ex #{@version} --unpack --output #{fetch_dir()}
      diff -ru #{fetch_dir()}/priv #{dir}
    """
  end

  defp installed_version do
    case Application.spec(:prom_ex, :vsn) do
      nil -> "неизвестна"
      vsn -> to_string(vsn)
    end
  end

  defp fetch_dir, do: Path.join(System.tmp_dir!(), "prom_ex-#{@version}")

  defp sum_or_nil(dir, name) do
    case File.read(Path.join(dir, name)) do
      {:ok, contents} -> sha256(contents)
      {:error, _reason} -> nil
    end
  end

  # ===== обновление =====

  @doc """
  Литерал `@sums` по текущему содержимому `deps/prom_ex/priv` — для отдельного коммита.

  Сторож ничего не обновляет сам: человек переносит upstream-изменения в дашборды библиотеки и
  вставляет напечатанное вместе с новой `@version`.
  """
  @spec snippet() :: String.t()

  def snippet do
    body =
      @sums
      |> Map.keys()
      |> Enum.sort()
      |> Enum.map_join("\n", fn name ->
        "  #{inspect(name)} => #{inspect(sum!(template_dir(), name))},"
      end)

    "@sums %{\n#{body}\n}\n"
  end

  # ---

  defp sum!(dir, name) do
    dir
    |> Path.join(name)
    |> File.read!()
    |> sha256()
  end

  # ===== общее =====

  defp sha256(contents), do: :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower)
end
