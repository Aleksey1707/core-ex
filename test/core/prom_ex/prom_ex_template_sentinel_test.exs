defmodule Core.PromExTemplateSentinelTest do
  @moduledoc """
  Сторож шаблонов `:prom_ex` (ADR-0116): суммы upstream-шаблонов штатных дашбордов и отказ
  с перечнем изменившихся файлов и командой сравнения версий.
  """

  use ExUnit.Case,
    async: true

  alias Core.PromEx.Dashboards
  alias Core.PromExTemplateSentinel

  test "суммы зафиксированы для каждого шаблона штатного набора" do
    expected =
      Dashboards.standard()
      |> Enum.map(&"#{&1}.json.eex")
      |> Enum.sort()

    assert Enum.sort(Map.keys(PromExTemplateSentinel.sums())) == expected
    assert Enum.all?(Map.values(PromExTemplateSentinel.sums()), &(&1 =~ ~r/\A[0-9a-f]{64}\z/))
  end

  test "upstream-шаблоны штатного набора совпадают с зафиксированными суммами" do
    assert PromExTemplateSentinel.changed() == []
    assert :ok = PromExTemplateSentinel.assert_unchanged!()
  end

  test "изменённый шаблон во временной копии роняет сторож с перечнем" do
    dir = copy_templates!()

    assert :ok = PromExTemplateSentinel.assert_unchanged!(dir)
    File.write!(Path.join(dir, "beam.json.eex"), "\n", [:append])

    assert PromExTemplateSentinel.changed(dir) == ["beam.json.eex"]

    error = assert_raise ExUnit.AssertionError, fn -> PromExTemplateSentinel.assert_unchanged!(dir) end

    assert error.message =~ "beam.json.eex"
    refute error.message =~ "application.json.eex"
    assert error.message =~ "mix hex.package fetch prom_ex #{PromExTemplateSentinel.version()}"
    assert error.message =~ "diff -ru"
  end

  test "пропавший шаблон — тоже расхождение, сообщение называет файл" do
    dir = copy_templates!()
    File.rm!(Path.join(dir, "ecto.json.eex"))

    assert PromExTemplateSentinel.changed(dir) == ["ecto.json.eex"]

    error = assert_raise ExUnit.AssertionError, fn -> PromExTemplateSentinel.assert_unchanged!(dir) end

    assert error.message =~ "ecto.json.eex"
    assert error.message =~ "файл не найден"
  end

  test "snippet/0 печатает литерал текущих сумм для отдельного коммита" do
    "@sums " <> literal = PromExTemplateSentinel.snippet()
    {sums, []} = Code.eval_string(literal)

    assert sums == PromExTemplateSentinel.sums()
  end

  defp copy_templates! do
    dest = Path.join(System.tmp_dir!(), "prom_ex-templates-#{System.unique_integer([:positive])}")
    source = PromExTemplateSentinel.template_dir()
    File.mkdir_p!(dest)

    for entry <- File.ls!(source) do
      File.cp_r!(Path.join(source, entry), Path.join(dest, entry))
    end

    on_exit(fn -> File.rm_rf!(dest) end)
    dest
  end
end
