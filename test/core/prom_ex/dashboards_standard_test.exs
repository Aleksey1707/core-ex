defmodule Core.PromEx.DashboardsStandardTest do
  @moduledoc """
  Штатные дашборды PromEx: рендер из шаблонов `:prom_ex`, миграция legacy-панелей и golden-выгрузки.

  `UPDATE_DASHBOARDS=1 mix test test/core/prom_ex/dashboards_standard_test.exs` перезаписывает
  golden-выгрузки в `test/support/fixtures/dashboards`.
  """

  use ExUnit.Case,
    async: true

  alias Core.PromEx.Dashboards
  alias Core.PromExFixture

  @golden Path.expand("../../support/fixtures/dashboards", __DIR__)

  test "каждый штатный дашборд совпадает с golden-выгрузкой" do
    for name <- Dashboards.standard() do
      rendered = Dashboards.render(PromExFixture.Standard, name) |> Jason.decode!()
      golden = Path.join(@golden, "#{name}.json")

      if System.get_env("UPDATE_DASHBOARDS") == "1" do
        File.write!(golden, Jason.encode!(rendered, pretty: true) <> "\n")
      else
        golden =
          golden
          |> File.read!()
          |> Jason.decode!()

        assert rendered == golden, "#{name}: выгрузка разошлась с golden"
      end
    end
  end

  test "в штатных дашбордах не остаётся панелей graph, мигрированы все 36" do
    panels =
      for name <- Dashboards.standard(),
          dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, name)),
          panel <- panels(dashboard),
          do: {name, panel}

    assert for({name, panel} <- panels, panel["type"] == "graph", do: {name, panel["title"]}) == []
    assert Enum.count(panels, fn {_name, panel} -> panel["type"] == "timeseries" end) == 36
  end

  test "заголовок и uid — от otp_app и имени, а не от title и модуля PromEx" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))

    assert dashboard["title"] == "MyApp - PromEx Beam Dashboard"
    assert dashboard["uid"] == Base.encode16(:crypto.hash(:md5, "my_app/beam"))
    assert dashboard["tags"] == ["PromEx", "BEAM", "my_app"]
  end

  test "мёртвые аннотации PromEx сняты, refresh — из assigns" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))

    assert Enum.map(dashboard["annotations"]["list"], & &1["type"]) == ["dashboard"]
    assert dashboard["refresh"] == "15s"
    assert Jason.decode!(Dashboards.render(PromExFixture.Tuned, :beam))["refresh"] == "30s"
  end

  test "beam: OTP Major Version не фильтрует несуществующую метку version" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam)), "OTP Major Version")

    refute Map.has_key?(panel, "transformations")
  end

  test "beam: Garbage Collection — вторая ось bytes с лог-шкалой и подписями" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam)), "Garbage Collection")
    defaults = panel["fieldConfig"]["defaults"]

    assert defaults["unit"] == "locale"
    assert defaults["custom"]["axisLabel"] == "Garbage Collections"

    assert properties(panel, "Garbage Collections") == [
             %{"id" => "custom.axisPlacement", "value" => "left"},
             %{"id" => "unit", "value" => "locale"},
             %{"id" => "custom.axisLabel", "value" => "Garbage Collections"}
           ]

    assert properties(panel, "Bytes Reclaimed") == [
             %{"id" => "custom.axisPlacement", "value" => "right"},
             %{"id" => "unit", "value" => "bytes"},
             %{"id" => "custom.axisLabel", "value" => "Reclaimed Bytes"},
             %{"id" => "custom.scaleDistribution", "value" => %{"type" => "log", "log" => 2}}
           ]
  end

  test "beam: VM Load — Context Switches на правой оси" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam)), "VM Load")

    assert properties(panel, "Context Switches") == [
             %{"id" => "custom.axisPlacement", "value" => "right"},
             %{"id" => "unit", "value" => "locale"},
             %{"id" => "custom.axisLabel", "value" => "Context Switch Count"}
           ]
  end

  test "мигрированные панели сохраняют подпись и min левой оси" do
    beam = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))
    allocated = panel(beam, "Allocated Memory")

    assert allocated["fieldConfig"]["defaults"]["min"] == 0
    refute Map.has_key?(allocated["fieldConfig"]["defaults"]["custom"], "axisLabel")

    processes = panel(beam, "Active BEAM Processes")
    assert processes["fieldConfig"]["defaults"]["min"] == 0
    assert processes["fieldConfig"]["defaults"]["custom"]["axisLabel"] == "Processes"

    phoenix = Jason.decode!(Dashboards.render(PromExFixture.Standard, :phoenix))
    requests = panel(phoenix, "Path Requests")
    assert requests["fieldConfig"]["defaults"]["min"] == 0
    assert requests["fieldConfig"]["defaults"]["custom"]["axisLabel"] == "Requests"
  end

  test "beam: System Limits — Thread Pool Size в regex и mapping" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))
    panel = panel(dashboard, "System Limits")
    [target] = panel["targets"]

    assert target["expr"] =~ "my_app_prom_ex_beam_system_thread_pool_size_info"
    assert system_limit_mapping(panel, "Thread Pool Size") == "my_app_prom_ex_beam_system_thread_pool_size_info"
  end

  test "beam: префикс System Limits — из beam_metric_prefix, а не литерал" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.BeamPrefix, :beam))
    panel = panel(dashboard, "System Limits")
    [target] = panel["targets"]

    assert target["expr"] =~ "custom_beam_system_thread_pool_size_info"
    assert system_limit_mapping(panel, "Thread Pool Size") == "custom_beam_system_thread_pool_size_info"
  end

  test "application: панели меток получают labelsToFields" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :application))

    for title <- [
          "Application Name",
          "Application Version",
          "Application Modules Loaded",
          "Application Git SHA",
          "Application Git Author"
        ] do
      assert panel(dashboard, title)["transformations"] ==
               [%{"id" => "labelsToFields", "options" => %{}}]
    end

    refute Map.has_key?(panel(dashboard, "Application Uptime"), "transformations")
  end

  test "phoenix: Server URL получает labelsToFields" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :phoenix))

    assert panel(dashboard, "Server URL")["transformations"] ==
             [%{"id" => "labelsToFields", "options" => %{}}]

    assert panel(dashboard, "Server Endpoint")["transformations"] ==
             [%{"id" => "labelsToFields", "options" => %{}}]

    refute Map.has_key?(panel(dashboard, "Apdex Score (Last 1h)"), "transformations")
  end

  test "phoenix: method в агрегациях среднего времени и размера" do
    dashboard = Jason.decode!(Dashboards.render(PromExFixture.Standard, :phoenix))

    for title <- ["Average HTTP Request Time", "Average HTTP Response Size"] do
      exprs = Enum.map(panel(dashboard, title)["targets"], & &1["expr"])

      assert exprs != []
      assert Enum.all?(exprs, &String.contains?(&1, "by(method, path, status)"))
    end
  end

  test "oban: метрики poll interval нет, демо-значения переменных сняты" do
    json = Dashboards.render(PromExFixture.Standard, :oban)
    variables = Jason.decode!(json)["templating"]["list"]

    refute json =~ "init_poll_interval_milliseconds"

    assert for(%{"name" => name} = variable <- variables, name in ["job", "instance"], do: variable["current"]) ==
             [%{}, %{}]
  end

  describe "migrate_graph_panels/1" do
    test "graph-панель: единица оси, линия, заливка, легенда и подсказка" do
      graph = %{
        "type" => "graph",
        "title" => "P",
        "id" => 1,
        "datasource" => "prom",
        "gridPos" => %{"x" => 0, "y" => 0, "w" => 12, "h" => 8},
        "targets" => [%{"expr" => "up", "refId" => "A"}],
        "description" => "d",
        "fill" => 1,
        "linewidth" => 2,
        "bars" => false,
        "points" => false,
        "nullPointMode" => "null",
        "stack" => false,
        "percentage" => false,
        "lines" => true,
        "legend" => %{"show" => true},
        "tooltip" => %{"shared" => true},
        "thresholds" => [],
        "timeFrom" => nil,
        "timeShift" => nil,
        "xaxis" => %{"mode" => "time"},
        "yaxes" => [%{"format" => "ms", "label" => "Response Time"}, %{"format" => "short"}],
        "yaxis" => %{"align" => true},
        "aliasColors" => %{},
        "seriesOverrides" => [],
        "pluginVersion" => "7.1.3",
        "options" => %{"alertThreshold" => true},
        "fieldConfig" => %{"defaults" => %{"custom" => %{}, "unit" => "short"}, "overrides" => []}
      }

      migrated =
        Dashboards.migrate_graph_panels(%{"panels" => [graph]})
        |> Map.fetch!("panels")
        |> hd()

      assert migrated["type"] == "timeseries"
      assert migrated["title"] == "P"
      assert migrated["description"] == "d"
      assert migrated["datasource"] == "prom"
      assert migrated["targets"] == graph["targets"]
      assert migrated["fieldConfig"]["defaults"]["unit"] == "ms"

      assert migrated["fieldConfig"]["defaults"]["custom"] == %{
               "lineWidth" => 2,
               "fillOpacity" => 10,
               "drawStyle" => "line",
               "showPoints" => "never",
               "axisLabel" => "Response Time"
             }

      assert migrated["options"] == %{
               "legend" => %{
                 "showLegend" => true,
                 "displayMode" => "table",
                 "placement" => "right",
                 "calcs" => ["lastNotNull", "max"],
                 "sortBy" => "Max",
                 "sortDesc" => true
               },
               "tooltip" => %{"mode" => "multi"}
             }

      assert Enum.all?(
               ~w(yaxes yaxis xaxis legend tooltip lines fill points bars thresholds pluginVersion),
               &(not Map.has_key?(migrated, &1))
             )
    end

    test "вторая ось: seriesOverrides → overrides byName с осью, единицей, подписью и лог-шкалой" do
      existing = %{
        "matcher" => %{"id" => "byName", "options" => "Keep"},
        "properties" => [%{"id" => "unit", "value" => "short"}]
      }

      graph = %{
        "type" => "graph",
        "title" => "P",
        "targets" => [],
        "yaxes" => [
          %{"format" => "locale", "label" => "Left", "min" => "0", "max" => "2048", "logBase" => 2},
          %{"format" => "bytes", "label" => "Right", "min" => "0", "max" => "1024", "logBase" => 2}
        ],
        "seriesOverrides" => [
          %{"alias" => "Left Series", "yaxis" => 1},
          %{"alias" => "Right Series", "yaxis" => 2},
          %{"alias" => "Ignored", "yaxis" => 3}
        ],
        "fieldConfig" => %{"defaults" => %{"custom" => %{}}, "overrides" => [existing]}
      }

      [panel] = Dashboards.migrate_graph_panels(%{"panels" => [graph]})["panels"]
      defaults = panel["fieldConfig"]["defaults"]

      assert defaults["unit"] == "locale"
      assert defaults["min"] == 0
      assert defaults["max"] == 2048

      assert defaults["custom"] == %{
               "lineWidth" => 1,
               "fillOpacity" => 0,
               "drawStyle" => "line",
               "showPoints" => "never",
               "axisLabel" => "Left",
               "scaleDistribution" => %{"type" => "log", "log" => 2}
             }

      assert panel["fieldConfig"]["overrides"] == [
               existing,
               %{
                 "matcher" => %{"id" => "byName", "options" => "Left Series"},
                 "properties" => [
                   %{"id" => "custom.axisPlacement", "value" => "left"},
                   %{"id" => "unit", "value" => "locale"},
                   %{"id" => "custom.axisLabel", "value" => "Left"},
                   %{"id" => "custom.scaleDistribution", "value" => %{"type" => "log", "log" => 2}}
                 ]
               },
               %{
                 "matcher" => %{"id" => "byName", "options" => "Right Series"},
                 "properties" => [
                   %{"id" => "custom.axisPlacement", "value" => "right"},
                   %{"id" => "unit", "value" => "bytes"},
                   %{"id" => "custom.axisLabel", "value" => "Right"},
                   %{"id" => "custom.scaleDistribution", "value" => %{"type" => "log", "log" => 2}}
                 ]
               }
             ]
    end

    test "points → showPoints always" do
      graph = %{"type" => "graph", "title" => "P", "points" => true, "targets" => []}
      [panel] = Dashboards.migrate_graph_panels(%{"panels" => [graph]})["panels"]

      assert get_in(panel, ["fieldConfig", "defaults", "custom", "showPoints"]) == "always"
    end

    test "bars → drawStyle bars, заливка ×10, повторный вызов ничего не меняет" do
      graph = %{"type" => "graph", "title" => "P", "bars" => true, "fill" => 2, "linewidth" => 1, "targets" => []}
      once = Dashboards.migrate_graph_panels(%{"panels" => [graph]})
      [panel] = Map.fetch!(once, "panels")
      custom = get_in(panel, ["fieldConfig", "defaults", "custom"])

      assert custom["drawStyle"] == "bars"
      assert custom["fillOpacity"] == 20
      assert Dashboards.migrate_graph_panels(once) == once
    end

    test "панели других типов не меняются, панели свёрнутого ряда мигрируют" do
      stat = %{"type" => "stat", "title" => "S", "targets" => []}

      row = %{
        "type" => "row",
        "title" => "R",
        "panels" => [%{"type" => "graph", "title" => "G", "yaxes" => [%{"format" => "s"}]}]
      }

      assert [stat, row] = Dashboards.migrate_graph_panels(%{"panels" => [stat, row]})["panels"]
      assert stat["type"] == "stat"
      assert [nested] = row["panels"]
      assert nested["type"] == "timeseries"
      assert nested["fieldConfig"]["defaults"]["unit"] == "s"
    end

    test "дашборд без панелей не меняется" do
      assert Dashboards.migrate_graph_panels(%{"title" => "t"}) == %{"title" => "t"}
    end
  end

  defp panel(dashboard, title), do: Enum.find(panels(dashboard), &(&1["title"] == title))

  defp panels(dashboard), do: Enum.flat_map(dashboard["panels"], &[&1 | Map.get(&1, "panels", [])])

  defp properties(panel, name) do
    panel["fieldConfig"]["overrides"]
    |> Enum.find(&(&1["matcher"]["options"] == name))
    |> Map.fetch!("properties")
  end

  defp system_limit_mapping(panel, text) do
    panel["fieldConfig"]["overrides"]
    |> Enum.flat_map(& &1["properties"])
    |> Enum.find_value(fn
      %{"id" => "mappings", "value" => mappings} ->
        Enum.find_value(mappings, fn
          %{"text" => ^text, "value" => value} -> value
          _ -> nil
        end)

      _ ->
        nil
    end)
  end
end
