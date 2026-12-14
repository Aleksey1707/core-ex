defmodule Core.PromEx.DashboardsStandardTest do
  @moduledoc """
  Штатные дашборды PromEx: рендер из шаблонов core, форма панелей, миграция legacy-панелей.

  Golden-выгрузок нет: исходник — шаблон, а рендер проверяется структурными тестами и нормой формы.
  """

  # assert_form!/3 объявляет метрики плагинов PromEx: Phoenix, Ecto и Oban заодно ставят
  # telemetry-прокси (глобальное состояние узла). Модуль синхронный, поставленные обработчики
  # снимаются в on_exit.
  use ExUnit.Case,
    async: false

  alias Core.PromEx.Dashboards
  alias Core.PromExFixture
  alias PromEx.DashboardRenderer

  setup_all do
    handlers = PromExFixture.telemetry_handler_ids()
    on_exit(fn -> PromExFixture.detach_new_handlers(handlers) end)
    :ok
  end

  @panels %{
    application: [
      "Application Uptime",
      "Dependency Information",
      "Application Name",
      "Application Git SHA",
      "Application Git Author",
      "Application Version",
      "Application Modules Loaded"
    ],
    beam: [
      "Overview",
      "Uptime",
      "OTP Compiler Options",
      "OTP Major Version",
      "Process Count",
      "System Information",
      "Port Count",
      "ETS Table Count",
      "System Limits",
      "Total Memory Usage",
      "Atom Count",
      "Details",
      "Allocated Memory",
      "Garbage Collection",
      "Normal Scheduler Status",
      "Dirty Scheduler Status",
      "VM Load",
      "Active BEAM Processes",
      "Atom Table Size",
      "Port IO",
      "ETS Tables",
      "Active Ports"
    ],
    phoenix: [
      "Overview",
      "Server Endpoint",
      "Server Port",
      "Server URL",
      "Apdex Score (Last 24h)",
      "Error Percentage (Last 24h)",
      "Data Transferred (Last 24h)",
      "Total Requests Received (Last 24h)",
      "Apdex Score (Last 1h)",
      "Error Percentage (Last 1h)",
      "Data Transferred (Last 1h)",
      "Total Requests Received (Last 1h)",
      "HTTP Details",
      "Request Time",
      "Response Payload Size",
      "Average HTTP Request Time",
      "Average HTTP Response Size",
      "Path Requests",
      "Response Status Codes",
      "Channel Details",
      "Channel Join Events",
      "Channel Message Handle Time",
      "Average Channel Response Time",
      "Socket Details",
      "Socket Connection Events",
      "Socket Connection Time",
      "Average Socket Connection Time"
    ],
    ecto: [
      "Overview",
      "Connection Idle Time (Average)",
      "Connection Queue Time (Average)",
      "Connection Decode Time (Average)",
      "Connection Execution Time (Average)",
      "Ecto Repo",
      "Database Host",
      "Database Name",
      "Pool Size",
      "Timeout Duration",
      "Query Details",
      "Average Total Execution Time",
      "Total Execution Time",
      "Average Query Execution Time",
      "Query Execution Time",
      "Operations Per Source",
      "Results Returned"
    ],
    oban: [
      "Overview",
      "Oban Time Limit Settings",
      "Available Jobs in Queue",
      "Oban Configuration",
      "Queue Concurrency Limits",
      "Processed Jobs (by $interval interval)",
      "Job Errors (by $interval interval)",
      "Jobs Enqueued (by $interval interval)",
      "Successful Job Processing Details",
      "Job Execution Time",
      "Job Queue Time",
      "Average Job Execution Time",
      "Average Job Queue Time",
      "Average Job Attempts",
      "Job Error Details",
      "Job Execution Time",
      "Job Queue Time",
      "Average Job Execution Time",
      "Average Job Queue Time",
      "Average Job Failure Attempts",
      "Queue Details",
      "Available Jobs per Queue",
      "Completed Jobs per Queue",
      "Executing Jobs per Queue",
      "Retryable Jobs per Queue",
      "Producer Details",
      "Producer Dispatch Time",
      "Producer Dispatch Count",
      "Average Dispatch Time",
      "Average Dispatch Count",
      "Average Exception Duration",
      "Circuit Breaker Details",
      "Circuit Trip Events (last 1 hour)",
      "Total Circuit Trip Events",
      "Circuit Open Events (last 1 hour)",
      "Total Circuit Open Events",
      "Circuit Breaker Trip Events",
      "Circuit Breaker Open Events"
    ]
  }

  test "каждый шаблон рендерится с тестовыми подстановками в валидный JSON" do
    for {name, titles} <- @panels do
      dashboard = Dashboards.render(PromExFixture.Standard, name) |> Jason.decode!()

      assert dashboard["title"] == "MyApp - #{label(name)}"
      assert Enum.map(dashboard["panels"], & &1["title"]) == titles
      assert dashboard["uid"] == Base.encode16(:crypto.hash(:md5, "my_app/#{name}"))
    end
  end

  test "uid стабилен и не зависит от модуля PromEx и набора плагинов" do
    for name <- Dashboards.standard() do
      assert uid(PromExFixture.Standard, name) == uid(PromExFixture.BeamPrefix, name)
    end
  end

  test "форма панелей штатных дашбордов соблюдена" do
    for name <- Dashboards.standard() do
      dashboard = Dashboards.render(PromExFixture.Standard, name) |> Jason.decode!()

      assert Dashboards.assert_form!(PromExFixture.Standard, {"#{name}.json", dashboard}) == :ok
    end
  end

  test "необъявленная метрика в штатном дашборде валит проверку" do
    panel = %{
      "type" => "stat",
      "title" => "Processes",
      "options" => %{},
      "targets" => [%{"expr" => ~s(my_app_prom_ex_beam_stats_typo{type="normal"}), "legendFormat" => "processes"}]
    }

    broken = %{"panels" => [panel], "templating" => %{"list" => []}}

    error =
      assert_raise Dashboards.FormError, fn ->
        Dashboards.assert_form!(PromExFixture.Standard, {"beam.json", broken})
      end

    assert error.violations == [
             %{
               dashboard: "beam.json",
               panel: "Processes",
               rule: :undeclared_metric,
               metric: "my_app_prom_ex_beam_stats_typo"
             }
           ]

    assert Exception.message(error) =~ "my_app_prom_ex_beam_stats_typo"
  end

  @tag :tmp_dir
  test "нарушение формы в штатном дашборде называет дашборд и панель", %{tmp_dir: dir} do
    broken = %{"panels" => [violating_panel()], "templating" => %{"list" => []}}
    File.write!(Path.join(dir, "beam.json"), Jason.encode!(broken))

    error = assert_raise Dashboards.FormError, fn -> Dashboards.assert_form!(PromExFixture.Standard, dir) end

    assert error.violations == [%{dashboard: "beam.json", panel: "Up", rule: :state_timeline, labels: ["component"]}]
    assert Exception.message(error) =~ "beam.json: Up — state_timeline (component)"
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

  test "beam: Garbage Collection — вторая ось Bps с лог-шкалой и подписями" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam)), "Garbage Collection")
    defaults = panel["fieldConfig"]["defaults"]

    assert defaults["unit"] == "ops"
    assert defaults["custom"]["axisLabel"] == "Garbage Collections"

    assert properties(panel, "Garbage Collections") == [
             %{"id" => "custom.axisPlacement", "value" => "left"},
             %{"id" => "unit", "value" => "ops"},
             %{"id" => "custom.axisLabel", "value" => "Garbage Collections"}
           ]

    assert properties(panel, "Bytes Reclaimed") == [
             %{"id" => "custom.axisPlacement", "value" => "right"},
             %{"id" => "unit", "value" => "Bps"},
             %{"id" => "custom.axisLabel", "value" => "Reclaimed Bytes"},
             %{"id" => "custom.scaleDistribution", "value" => %{"type" => "log", "log" => 2}}
           ]
  end

  test "beam: VM Load — Context Switches на правой оси" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam)), "VM Load")

    assert properties(panel, "Context Switches") == [
             %{"id" => "custom.axisPlacement", "value" => "right"},
             %{"id" => "unit", "value" => "ops"},
             %{"id" => "custom.axisLabel", "value" => "Context Switch Count"}
           ]
  end

  test "скорости получают Bps и ops, счётчики и таблицы остаются locale" do
    beam = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))

    gc = panel(beam, "Garbage Collection")
    assert unit(gc) == "ops"
    assert unit_property(gc, "Garbage Collections") == "ops"
    assert unit_property(gc, "Bytes Reclaimed") == "Bps"

    vm = panel(beam, "VM Load")
    assert unit(vm) == "ops"
    assert unit_property(vm, "Reductions") == "ops"
    assert unit_property(vm, "Context Switches") == "ops"

    assert unit(panel(beam, "Port IO")) == "Bps"

    phoenix = Jason.decode!(Dashboards.render(PromExFixture.Standard, :phoenix))

    for title <- ["Path Requests", "Response Status Codes", "Channel Join Events", "Socket Connection Events"] do
      assert unit(panel(phoenix, title)) == "ops"
    end

    ecto = Jason.decode!(Dashboards.render(PromExFixture.Standard, :ecto))
    oban = Jason.decode!(Dashboards.render(PromExFixture.Standard, :oban))

    # не скорости: increase за интервал, сводка-счётчик и таблица сохраняют locale
    assert unit(panel(ecto, "Operations Per Source")) == "locale"
    assert unit(panel(phoenix, "Total Requests Received (Last 1h)")) == "locale"
    assert unit(panel(oban, "Queue Concurrency Limits")) == "locale"
  end

  # Upstream PromEx рисовал эти панели с `nullPointMode: "null as zero"`. В `timeseries` Grafana 11
  # такого механизма нет: `noValue` показывает значение только для поля без данных целиком, а
  # разрывы Prometheus — отсутствующие точки, которые не заполняет ни одна трансформация.
  # Ближайшее рабочее поведение — `custom.spanNulls: true`: линия без разрыва. Нули вместо разрыва
  # Grafana 11 не рисует — это ограничение проверяет стендовый дымовой тест и ручная приёмка.
  test "нули вместо пропусков: spanNulls убирает разрыв, но не рисует ноль (Grafana 11)" do
    expected = %{
      beam: [
        "Allocated Memory",
        "Garbage Collection",
        "Normal Scheduler Status",
        "Dirty Scheduler Status",
        "VM Load",
        "Atom Table Size",
        "Port IO",
        "ETS Tables",
        "Active Ports"
      ],
      phoenix: [
        "Average HTTP Request Time",
        "Average HTTP Response Size",
        "Path Requests",
        "Response Status Codes",
        "Channel Join Events",
        "Average Channel Response Time",
        "Socket Connection Events",
        "Average Socket Connection Time"
      ],
      ecto: ["Average Total Execution Time", "Average Query Execution Time", "Operations Per Source"],
      oban: [
        "Average Job Execution Time",
        "Average Job Queue Time",
        "Average Job Attempts",
        "Average Job Execution Time",
        "Average Job Queue Time",
        "Average Job Failure Attempts",
        "Available Jobs per Queue",
        "Completed Jobs per Queue",
        "Executing Jobs per Queue",
        "Retryable Jobs per Queue"
      ]
    }

    connected =
      for {name, _titles} <- expected,
          panel <- panels(Jason.decode!(Dashboards.render(PromExFixture.Standard, name))),
          get_in(panel, ["fieldConfig", "defaults", "custom", "spanNulls"]) == true,
          do: {name, panel["title"]}

    expected_pairs =
      expected
      |> Enum.flat_map(fn {name, titles} -> Enum.map(titles, &{name, &1}) end)
      |> Enum.sort()

    assert Enum.sort(connected) == expected_pairs

    assert length(connected) == 30

    beam = Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))
    oban = Jason.decode!(Dashboards.render(PromExFixture.Standard, :oban))

    for {dashboard, title} <- [{beam, "Active BEAM Processes"}, {oban, "Average Dispatch Time"}] do
      refute get_in(panel(dashboard, title), ["fieldConfig", "defaults", "custom", "spanNulls"])
    end
  end

  test "application: Dependency Information показывает Status — Started/Loaded" do
    panel = panel(Jason.decode!(Dashboards.render(PromExFixture.Standard, :application)), "Dependency Information")
    [organize] = panel["transformations"]
    options = organize["options"]

    refute Map.has_key?(options["excludeByName"], "Value")
    assert options["renameByName"]["Value"] == "Status"
    assert Map.has_key?(options["indexByName"], "Value")

    assert panel
           |> properties("Status")
           |> Enum.find_value(fn
             %{"id" => "mappings", "value" => mappings} -> Enum.map(mappings, & &1["text"])
             _ -> nil
           end) == ["Started", "Loaded"]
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
    test "legacy-дашборд приложения: все graph-панели шаблонов PromEx мигрируют, остальные не меняются" do
      for name <- Dashboards.standard() do
        legacy = legacy_dashboard(name)
        migrated = Dashboards.migrate_graph_panels(legacy)

        assert Enum.map(panels(migrated), & &1["type"]) ==
                 Enum.map(panels(legacy), fn
                   %{"type" => "graph"} -> "timeseries"
                   panel -> panel["type"]
                 end)

        assert migrated |> Dashboards.migrate_graph_panels() == migrated
      end
    end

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

  defp uid(prom_ex, name) do
    prom_ex
    |> Dashboards.render(name)
    |> Jason.decode!()
    |> Map.fetch!("uid")
  end

  defp label(:application), do: "PromEx Application Dashboard"
  defp label(:beam), do: "PromEx Beam Dashboard"
  defp label(:phoenix), do: "PromEx Phoenix Dashboard"
  defp label(:ecto), do: "PromEx Ecto Dashboard"
  defp label(:oban), do: "PromEx Oban Dashboard"

  defp violating_panel do
    %{
      "type" => "state-timeline",
      "title" => "Up",
      "options" => %{},
      "targets" => [
        %{"expr" => ~s(my_app_prom_ex_beam_stats_process_count{type="normal"}), "legendFormat" => "{{component}}"}
      ]
    }
  end

  defp panel(dashboard, title), do: Enum.find(panels(dashboard), &(&1["title"] == title))

  defp panels(dashboard), do: Enum.flat_map(dashboard["panels"], &[&1 | Map.get(&1, "panels", [])])

  defp legacy_dashboard(name) do
    :prom_ex
    |> DashboardRenderer.build("#{name}.json", :my_app)
    |> DashboardRenderer.merge_assigns(
      otp_app: :my_app,
      title: "MyApp - PromEx Legacy Dashboard",
      datasource_id: "prometheus",
      default_selected_interval: "30s"
    )
    |> DashboardRenderer.render_dashboard(PromExFixture.Standard)
    |> DashboardRenderer.decode_dashboard()
    |> Map.fetch!(:decoded_dashboard)
  end

  defp properties(panel, name) do
    panel["fieldConfig"]["overrides"]
    |> Enum.find(&(&1["matcher"]["options"] == name))
    |> Map.fetch!("properties")
  end

  defp unit(panel), do: get_in(panel, ["fieldConfig", "defaults", "unit"])

  defp unit_property(panel, series) do
    panel
    |> properties(series)
    |> Enum.find_value(fn
      %{"id" => "unit", "value" => unit} -> unit
      _ -> nil
    end)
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
