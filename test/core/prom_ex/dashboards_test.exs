defmodule Core.PromEx.DashboardsTest do
  # assert_form!/3 объявляет метрики плагинов PromEx: Phoenix, Ecto и Oban заодно ставят
  # telemetry-прокси (глобальное состояние узла). Модуль синхронный, поставленные обработчики
  # снимаются в on_exit.
  use ExUnit.Case,
    async: false

  alias Core.PromEx.Dashboards
  alias Core.PromExFixture

  setup_all do
    handlers = PromExFixture.telemetry_handler_ids()
    on_exit(fn -> PromExFixture.detach_new_handlers(handlers) end)
    :ok
  end

  describe "render/2" do
    test "дашборд outbox — JSON с префиксом, заголовком, тегами и datasource приложения" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :outbox) |> Jason.decode!()

      assert dashboard["title"] == "MyApp - Outbox"
      assert dashboard["tags"] == ["PromEx", "Outbox", "my_app"]
      assert dashboard["uid"] =~ ~r/^[0-9A-F]{32}$/

      exprs = exprs(dashboard)
      assert exprs != []
      assert Enum.all?(exprs, &(&1 =~ "my_app_prom_ex_outbox_"))
      assert Enum.all?(datasources(dashboard), &(&1 == "prometheus"))
    end

    test "пороги стат-панелей — умолчания библиотеки" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :outbox) |> Jason.decode!()

      assert thresholds(dashboard, "Queue depth by status") == [100, 500]
      assert thresholds(dashboard, "Oldest new age") == [30, 120]
      assert thresholds(dashboard, "Expired locks") == [1, 10]
    end

    test "dashboard_assigns/0 перекрывает пороги и префикс, но не заголовок" do
      dashboard = Dashboards.render(PromExFixture.Tuned, :outbox) |> Jason.decode!()

      assert thresholds(dashboard, "Queue depth by status") == [7, 70]
      assert thresholds(dashboard, "Oldest new age") == [30, 60]
      assert Enum.all?(exprs(dashboard), &(&1 =~ "legacy_outbox_"))
      assert Enum.all?(datasources(dashboard), &(&1 == "metrics"))
      assert dashboard["title"] == "OtherApp - Outbox"
      assert dashboard["tags"] == ["PromEx", "Outbox", "other_app"]
    end

    test "нестандартный outbox_oldest_age_critical — один критический порог у графика и stat" do
      dashboard = Dashboards.render(PromExFixture.Tuned, :outbox) |> Jason.decode!()

      stat = thresholds(dashboard, "Oldest new age")
      series = thresholds(dashboard, "Oldest new age", "timeseries")

      assert series == [60]
      assert List.last(stat) == List.last(series)
    end

    test "app_title в dashboard_assigns/0 — имя приложения в заголовке, uid прежний" do
      dashboard = Dashboards.render(PromExFixture.AppTitle, :outbox) |> Jason.decode!()
      default = Dashboards.render(PromExFixture.Outbox, :outbox) |> Jason.decode!()

      assert dashboard["title"] == "Мой сервис - Outbox"
      assert dashboard["uid"] == default["uid"]
    end

    test "refresh — умолчание 15s, переопределяется dashboard_assigns/0" do
      assert Jason.decode!(Dashboards.render(PromExFixture.Outbox, :outbox))["refresh"] == "15s"
      assert Jason.decode!(Dashboards.render(PromExFixture.Tuned, :outbox))["refresh"] == "30s"
      assert Jason.decode!(Dashboards.render(PromExFixture.Standard, :beam))["refresh"] == "15s"
    end

    test "префикс и единица длительности — из опций плагина в plugins/0" do
      dashboard = Jason.decode!(Dashboards.render(PromExFixture.Custom, :outbox))
      exprs = exprs(dashboard)

      assert Enum.all?(exprs, &(&1 =~ "custom_outbox_"))
      assert Enum.any?(exprs, &(&1 =~ "custom_outbox_poller_duration_seconds_bucket"))
      assert unit(dashboard, "Poller duration p95") == "s"
      assert unit(Jason.decode!(Dashboards.render(PromExFixture.Outbox, :outbox)), "Poller duration p95") == "ms"
    end

    test "uid — от otp_app и имени дашборда, а не от имени модуля PromEx" do
      uid = fn prom_ex, name -> Jason.decode!(Dashboards.render(prom_ex, name))["uid"] end

      assert uid.(PromExFixture.Outbox, :outbox) == uid.(PromExFixture.Bare, :outbox)
      assert uid.(PromExFixture.Tuned, :outbox) == uid.(PromExFixture.OtherApp, :outbox)
      refute uid.(PromExFixture.Outbox, :outbox) == uid.(PromExFixture.OtherApp, :outbox)
      refute uid.(PromExFixture.Outbox, :outbox) == uid.(PromExFixture.Outbox, :es)
    end

    test "uid в пределах 40 символов Grafana при длинном otp_app" do
      assert Jason.decode!(Dashboards.render(PromExFixture.LongApp, :outbox))["uid"] =~ ~r/^[0-9A-F]{32}$/
    end

    test "дашборды mq и kafka — заголовок, теги и префикс метрик Core.Mq.PromEx" do
      for {prom_ex, name, label} <- [{PromExFixture.MqBare, :mq, "MQ"}, {PromExFixture.MqKafka, :kafka, "Kafka"}] do
        dashboard = Dashboards.render(prom_ex, name) |> Jason.decode!()

        assert dashboard["title"] == "MyApp - #{label}"
        assert dashboard["tags"] == ["PromEx", label, "my_app"]
        assert Enum.all?(exprs(dashboard), &(&1 =~ "my_app_prom_ex_mq_"))
      end
    end

    test "префикс и единица длительности mq — из опций Core.Mq.PromEx" do
      dashboard = Jason.decode!(Dashboards.render(PromExFixture.MqStream, :mq))
      exprs = exprs(dashboard)

      assert Enum.all?(exprs, &(&1 =~ "custom_mq_"))
      assert Enum.any?(exprs, &(&1 =~ "custom_mq_publish_duration_seconds_bucket"))

      assert get_in(
               Enum.find(dashboard["panels"], &(&1["title"] == "Publish duration p95")),
               ~w(fieldConfig defaults unit)
             ) == "s"
    end

    test "порог отставания kafka — умолчание библиотеки, перекрывается dashboard_assigns/0" do
      backlog = fn prom_ex -> thresholds(Jason.decode!(Dashboards.render(prom_ex, :kafka)), "Max backlog") end

      assert backlog.(PromExFixture.Outbox) == [1000]
      assert backlog.(PromExFixture.MqKafka) == [5000]
    end

    test "без datasource_id в dashboard_assigns/0 — ArgumentError" do
      assert_raise ArgumentError, ~r/NoDatasource.dashboard_assigns\/0 — ожидается datasource_id/, fn ->
        Dashboards.render(PromExFixture.NoDatasource, :outbox)
      end
    end

    test "app_title не непустой строкой — ArgumentError" do
      assert_raise ArgumentError,
                   ~r/^Core.PromEx.Dashboards.render\/2: .*BadAppTitle.dashboard_assigns\/0 — ожидается app_title/,
                   fn ->
                     Dashboards.render(PromExFixture.BadAppTitle, :outbox)
                   end
    end

    test "дашборд es — префикс, заголовок, пороги отставания и проекции переменной дашборда" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :es) |> Jason.decode!()

      assert dashboard["title"] == "MyApp - Event Sourcing"
      assert dashboard["tags"] == ["PromEx", "Es", "my_app"]
      assert Enum.all?(exprs(dashboard), &(&1 =~ "my_app_prom_ex_es_"))
      assert Enum.any?(exprs(dashboard), &(&1 =~ "my_app_prom_ex_es_projection_duration_milliseconds_bucket"))
      assert thresholds(dashboard, "Projection lag (max)") == [30, 60]
      assert unit(dashboard, "Aggregate load duration p95") == "ms"
      assert variable_names(dashboard) == ~w(job instance projection type)
    end

    test "дашборд cache — префикс, заголовок, пороги hit ratio и кеши переменной дашборда" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :cache) |> Jason.decode!()

      assert dashboard["title"] == "MyApp - Cache"
      assert dashboard["tags"] == ["PromEx", "Cache", "my_app"]
      assert Enum.all?(exprs(dashboard), &(&1 =~ "my_app_prom_ex_cache_"))
      assert thresholds(dashboard, "Hit ratio (5m, min)") == [0.5, 0.9]
      assert variable_names(dashboard) == ~w(job instance cache)
    end

    test "es и cache: префикс и единица длительности — из опций плагинов, пороги — из dashboard_assigns/0" do
      es = Jason.decode!(Dashboards.render(PromExFixture.EsCache, :es))
      cache = Jason.decode!(Dashboards.render(PromExFixture.EsCache, :cache))

      assert Enum.all?(exprs(es), &(&1 =~ "custom_es_"))
      assert Enum.any?(exprs(es), &(&1 =~ "custom_es_aggregate_load_duration_seconds_bucket"))
      assert unit(es, "Aggregate load duration p95") == "s"
      assert thresholds(es, "Projection lag (max)") == [5, 15]
      assert Enum.all?(exprs(cache), &(&1 =~ "custom_cache_"))
      assert thresholds(cache, "Hit ratio (5m, min)") == [0.7, 0.95]
    end
  end

  describe "шаблоны библиотеки" do
    test "префикс метрик — только от otp_app приложения" do
      for name <- Dashboards.names() do
        json = Dashboards.render(PromExFixture.Outbox, name)
        prefixes = Enum.uniq(List.flatten(Regex.scan(~r/[a-z0-9_]*?_prom_ex_/, json)))

        assert prefixes == ["my_app_prom_ex_"], "#{name}: чужой префикс #{inspect(prefixes)}"
      end
    end

    test "форма панелей соблюдена" do
      for name <- Dashboards.names() do
        dashboard = Jason.decode!(Dashboards.render(PromExFixture.Outbox, name))
        assert Dashboards.assert_form!(PromExFixture.Outbox, {"#{name}.json", dashboard}) == :ok
      end

      custom = Jason.decode!(Dashboards.render(PromExFixture.Custom, :outbox))
      assert Dashboards.assert_form!(PromExFixture.Custom, {"outbox.json", custom}) == :ok
    end

    test "id панелей уникальны внутри дашборда" do
      for name <- Dashboards.names() do
        ids = for panel <- panels(Jason.decode!(Dashboards.render(PromExFixture.Outbox, name))), do: panel["id"]

        assert ids == Enum.uniq(ids), "#{name}: id панелей повторяются"
      end
    end
  end

  describe "defaults/1" do
    test "дашборд подсистемы входит, если в plugins/0 есть её плагин" do
      assert Dashboards.defaults(PromExFixture.Outbox) == [:outbox, :beam]
      assert Dashboards.defaults(PromExFixture.Tuned) == [:outbox]
      assert Dashboards.defaults(PromExFixture.Runtime) == [:workers, :container, :external]
    end

    test "без плагина подсистемы её дашборда нет, штатный beam — по плагину" do
      assert Dashboards.defaults(PromExFixture.Bare) == [:beam]
    end

    test "штатные дашборды PromEx — по наличию их плагинов" do
      assert Dashboards.defaults(PromExFixture.Standard) == [:application, :beam, :phoenix, :ecto, :oban]
      assert Dashboards.standard() == [:application, :beam, :phoenix, :ecto, :oban]
    end

    test "mq — при stream_readers: у Core.Mq.PromEx, kafka — при kafka_readers:" do
      assert Dashboards.defaults(PromExFixture.MqStream) == [:mq]
      assert Dashboards.defaults(PromExFixture.MqKafka) == [:kafka]
    end

    test "readers: без stream_readers: не даёт mq: плагин этот ключ не читает" do
      assert Dashboards.defaults(PromExFixture.MqReaders) == []
    end

    test "Core.Mq.PromEx без читателей не даёт ни mq, ни kafka" do
      assert Dashboards.defaults(PromExFixture.MqBare) == []
    end

    test "es и cache — по плагинам Core.Es.PromEx и Core.Cache.PromEx" do
      assert Dashboards.defaults(PromExFixture.EsCache) == [:es, :cache]
    end
  end

  describe "names/0" do
    test "совпадает с типом name" do
      {:ok, types} = Code.Typespec.fetch_types(Dashboards)
      [union] = for {:type, {:name, union, []}} <- types, do: union
      {:type, _, :union, atoms} = union

      assert Enum.sort(for({:atom, _, atom} <- atoms, do: atom)) == Enum.sort(Dashboards.names())
    end
  end

  @lag_expr ~s(my_app_prom_ex_es_projection_lag{projection=~"$projection"})
  @lag_unfiltered "my_app_prom_ex_es_projection_lag"
  @table_legend %{
    "displayMode" => "table",
    "placement" => "right",
    "calcs" => ~w(lastNotNull max),
    "sortBy" => "Max",
    "sortDesc" => true
  }
  @down_expr ~s(1 - my_app_prom_ex_workers_up{component=~"$component"})
  @state_legend %{
    "displayMode" => "list",
    "placement" => "right",
    "calcs" => []
  }
  @state_tooltip %{
    "mode" => "multi",
    "hideZeros" => true
  }

  describe "form_violations/3" do
    test "сводка с фиксированной меткой и legendFormat — норма" do
      summary = panel("stat", "Queue", [target("my_app_prom_ex_outbox_queue_count", "{{status}}")])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"d.json", dashboard([summary])}) == []
    end

    test "сводка с растущей меткой или без legendFormat — нарушение" do
      growing = panel("gauge", "By cache", [target("min(my_app_prom_ex_cache_size)", "{{cache}}")])
      unnamed = panel("bargauge", "Unnamed", [%{"expr" => "max(my_app_prom_ex_workers_up)"}])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"d.json", dashboard([growing, unnamed])}) == [
               %{dashboard: "d.json", panel: "By cache", rule: :summary_legend, labels: ["cache"]},
               %{dashboard: "d.json", panel: "Unnamed", rule: :summary_legend, labels: []}
             ]
    end

    test "явный legendFormat: null — нарушение :summary_legend, а не падение" do
      summary = panel("stat", "Queue", [%{"expr" => "max(my_app_prom_ex_outbox_queue_count)", "legendFormat" => nil}])

      assert violations(dashboard([summary])) == [violation("Queue", :summary_legend, [])]
    end

    test "operation фиксирована только при system в запросе" do
      for matcher <- ~w(= != =~ !~) do
        expr = ~s|sum by (operation) (rate(my_app_prom_ex_external_call_total{system#{matcher}"$system"}[5m]))|
        fixed = panel("stat", "By operation", [target(expr, "{{operation}}")])

        assert violations(dashboard([fixed])) == [], "system#{matcher} должен фиксировать operation"
      end

      growing =
        panel("stat", "By operation", [
          target("sum by (operation) (rate(my_app_prom_ex_external_call_total[5m]))", "{{operation}}")
        ])

      assert violations(dashboard([growing])) == [violation("By operation", :summary_legend, ["operation"])]
    end

    test "system= внутри строкового литерала не фиксирует operation" do
      expr = ~s|sum by (operation) (rate(my_app_prom_ex_external_call_total{path=~"system=down"}[5m]))|
      summary = panel("stat", "By operation", [target(expr, "{{operation}}")])

      assert violations(dashboard([summary])) == [violation("By operation", :summary_legend, ["operation"])]
    end

    test "system=down в одинарных кавычках не фиксирует operation" do
      expr = ~S|sum by (operation) (rate(my_app_prom_ex_external_call_total{path=~'system=down'}[5m]))|
      summary = panel("stat", "By operation", [target(expr, "{{operation}}")])

      assert violations(dashboard([summary])) == [violation("By operation", :summary_legend, ["operation"])]
    end

    test "by (...) внутри строкового литерала не даёт растущую метку" do
      expr = ~s|max(my_app_prom_ex_workers_up{path=~"by (projection)"})|
      summary = panel("stat", "Up", [target(expr, "up")])

      assert violations(dashboard([summary])) == []
    end

    test "by (projection) в backtick не даёт группировку" do
      expr = ~S|max(my_app_prom_ex_workers_up{path=~`by (projection)`})|
      summary = panel("stat", "Up", [target(expr, "up")])

      assert violations(dashboard([summary])) == []
    end

    test ") внутри строкового литерала не ломает вложенную агрегацию" do
      expr = ~s|count(my_app_prom_ex_workers_up{path=~")"} + max by (component) (my_app_prom_ex_workers_up))|
      summary = panel("stat", "Up", [target(expr, "up")])

      assert violations(dashboard([summary])) == []
    end

    test ") в одинарной и backtick строке не ломает вложенную агрегацию" do
      single = ~S|count(my_app_prom_ex_workers_up{path=~')'} + max by (component) (my_app_prom_ex_workers_up))|
      raw = ~S|count(my_app_prom_ex_workers_up{path=~`)`} + max by (component) (my_app_prom_ex_workers_up))|

      panels = [
        panel("stat", "Single", [target(single, "up")]),
        panel("stat", "Raw", [target(raw, "up")])
      ]

      assert violations(dashboard(panels)) == []
    end

    test "state-timeline с фиксированной меткой — норма, с растущей — нарушение" do
      fixed = panel("state-timeline", "Cycles", [target("my_app_prom_ex_outbox_poller_cycles_total", "{{result}}")])
      growing = panel("state-timeline", "Up", [target("my_app_prom_ex_workers_up", "{{component}}")])

      assert violations(dashboard([fixed])) == []
      assert violations(dashboard([growing])) == [violation("Up", :state_timeline, ["component"])]
    end

    test "график с растущей меткой: легенда-таблица справа и фильтр переменной — норма" do
      series = panel("timeseries", "Lag", [target(@lag_expr, "{{projection}}")], %{"legend" => @table_legend})

      assert violations(dashboard([series], [variable("projection")])) == []
    end

    test "график с растущей меткой и легендой-списком — нарушение" do
      legend = %{@table_legend | "displayMode" => "list", "placement" => "bottom"}
      series = panel("timeseries", "Lag", [target(@lag_expr, "{{projection}}")], %{"legend" => legend})

      assert violations(dashboard([series], [variable("projection")])) ==
               [violation("Lag", :timeseries_legend, ["projection"])]
    end

    test "растущая метка без фильтра переменной дашборда — нарушение" do
      unfiltered = panel("timeseries", "Lag", [target(@lag_unfiltered, "{{projection}}")], %{"legend" => @table_legend})
      filtered = panel("timeseries", "Lag 2", [target(@lag_expr, "{{projection}}")], %{"legend" => @table_legend})
      single = Map.merge(variable("projection"), %{"multi" => false, "includeAll" => false})

      assert violations(dashboard([unfiltered], [variable("projection")])) ==
               [violation("Lag", :variable_filter, ["projection"])]

      assert violations(dashboard([filtered])) == [violation("Lag 2", :variable_filter, ["projection"])]
      assert violations(dashboard([filtered], [single])) == [violation("Lag 2", :variable_filter, ["projection"])]
    end

    test "фильтр переменной внутри строкового литерала не считается фильтром" do
      double =
        ~S|sum by (projection) (rate(my_app_prom_ex_es_projection_cycles_total{path=~"projection=~\"$projection\""}[5m]))|

      single =
        ~S|sum by (projection) (rate(my_app_prom_ex_es_projection_cycles_total{path=~'projection=~"$projection"'}[5m]))|

      panels = [
        panel("timeseries", "Double", [target(double, "cycles")], %{"legend" => @table_legend}),
        panel("timeseries", "Single", [target(single, "cycles")], %{"legend" => @table_legend})
      ]

      assert violations(dashboard(panels, [variable("projection")])) == [
               violation("Double", :variable_filter, ["projection"]),
               violation("Single", :variable_filter, ["projection"])
             ]
    end

    test "barchart и piechart с растущей меткой — без :variable_filter" do
      expr = "sum by (projection) (rate(my_app_prom_ex_es_projection_cycles_total[5m]))"
      bar = panel("barchart", "Lag by projection", [target(expr, "{{projection}}")])
      pie = panel("piechart", "Lag share", [target(expr, "{{projection}}")])

      assert violations(dashboard([bar, pie])) == []
    end

    test "растущая метка из by (...) запроса ловится и без неё в легенде" do
      unfiltered =
        panel("timeseries", "Lag", [
          target("sum by (projection) (rate(my_app_prom_ex_es_projection_cycles_total[5m]))", "cycles")
        ])

      filtered_expr =
        ~s|sum by (projection) (rate(my_app_prom_ex_es_projection_cycles_total{projection=~"$projection"}[5m]))|

      filtered = panel("timeseries", "Cycles", [target(filtered_expr, "cycles")], %{"legend" => @table_legend})

      assert violations(dashboard([unfiltered])) == [
               violation("Lag", :timeseries_legend, ["projection"]),
               violation("Lag", :variable_filter, ["projection"])
             ]

      assert violations(dashboard([filtered], [variable("projection")])) == []
    end

    test "итоговые метки задаёт внешняя агрегация" do
      collapsed =
        panel("stat", "Topics without lease", [
          target("count(max by (component, topic) (my_app_prom_ex_workers_up))", "no lease")
        ])

      grouped =
        panel("stat", "By topic", [
          target("sum by (topic) (max by (component, topic) (my_app_prom_ex_workers_up))", "{{topic}}")
        ])

      assert violations(dashboard([collapsed])) == []
      assert violations(dashboard([grouped])) == [violation("By topic", :summary_legend, ["topic"])]
    end

    test "le и метки окружения в by (...) не считаются растущими" do
      hist =
        panel("stat", "P95", [
          target("histogram_quantile(0.95, sum by (le, projection) (my_app_prom_ex_es_projection_lag_seconds))", "p95")
        ])

      env = panel("stat", "Up", [target("sum by (job, instance, component) (my_app_prom_ex_workers_up)", "up")])
      quantile = panel("stat", "Size", [target("sum by (quantile, cache) (my_app_prom_ex_cache_size)", "size")])

      assert violations(dashboard([hist, env, quantile])) == [
               violation("P95", :summary_legend, ["projection"]),
               violation("Up", :summary_legend, ["component"]),
               violation("Size", :summary_legend, ["cache"])
             ]
    end

    test "without и on не разбираются" do
      without = panel("stat", "Up", [target("sum without (component) (my_app_prom_ex_workers_up)", "up")])

      on =
        panel("stat", "Lag", [
          target(
            "max(my_app_prom_ex_es_projection_lag_seconds) and on (projection) my_app_prom_ex_es_projection_rebuilding",
            "lag"
          )
        ])

      assert violations(dashboard([without, on])) == []
    end

    test "состояние «1 = проблема»: легенда-список без calcs и подсказка multi с hideZeros — норма" do
      options = %{"legend" => @state_legend, "tooltip" => @state_tooltip}
      state = panel("timeseries", "Down", [target(@down_expr, "{{component}}")], options)

      assert violations(dashboard([state], [variable("component")])) == []
    end

    test "состояние с легендой-таблицей или подсказкой с нулями — нарушение" do
      table = panel("timeseries", "Down", [target(@down_expr, "{{component}}")], %{"legend" => @table_legend})
      zeros = %{"legend" => @state_legend, "tooltip" => %{"mode" => "multi", "hideZeros" => false}}
      noisy = panel("timeseries", "Down 2", [target(@down_expr, "{{component}}")], zeros)

      assert violations(dashboard([table, noisy], [variable("component")])) == [
               violation("Down", :state_legend, ["component"]),
               violation("Down 2", :state_legend, ["component"])
             ]
    end

    test "таблица с растущей меткой освобождена" do
      table = panel("table", "Lag", [target(@lag_unfiltered, "{{projection}}")])

      assert violations(dashboard([table])) == []
    end

    test "fixed_labels: расширяет закрытый список фиксированных меток" do
      summary = panel("stat", "By tenant tier", [target("sum by (tier) (my_app_prom_ex_billing_total)", "{{tier}}")])

      assert violations(dashboard([summary])) == [violation("By tenant tier", :summary_legend, ["tier"])]
      assert violations(dashboard([summary]), fixed_labels: ["tier"]) == []
    end

    test "запросы на метриках плагина со своим metric_prefix: проверяются" do
      growing = panel("stat", "By cache", [target("min(custom_outbox_queue_count)", "{{cache}}")])

      assert Dashboards.form_violations(PromExFixture.Custom, {"d.json", dashboard([growing])}) ==
               [violation("By cache", :summary_legend, ["cache"])]

      assert violations(dashboard([growing])) == []
    end

    test "метки экспортёров и метрики без префикса приложения не проверяются" do
      exporter = panel("stat", "Connections", [target("sum by (datname) (pg_stat_activity_count)", "{{datname}}")])
      other = panel("stat", "Other app", [target("other_app_prom_ex_workers_up", "{{component}}")])

      assert violations(dashboard([exporter, other])) == []
    end

    test "панели свёрнутого ряда проверяются" do
      nested = panel("state-timeline", "Up", [target("my_app_prom_ex_workers_up", "{{component}}")])
      row = %{"type" => "row", "title" => "Workers", "panels" => [nested]}

      assert violations(dashboard([row])) == [violation("Up", :state_timeline, ["component"])]
    end

    test "дашборд без templating и панель без title — нарушение, а не отказ" do
      untitled = %{"type" => "timeseries", "targets" => [target(@lag_unfiltered, "{{projection}}")]}
      bare = %{"panels" => [untitled]}

      assert violations(bare) == [
               violation("", :timeseries_legend, ["projection"]),
               violation("", :variable_filter, ["projection"])
             ]

      assert violations(%{}) == []
    end

    @tag :tmp_dir
    test "каталог: нарушения с именем файла, штатные выгрузки проверяются", %{tmp_dir: dir} do
      growing =
        panel("state-timeline", "Up", [target(~s(my_app_prom_ex_beam_stats_process_count{type="normal"}), "{{type}}")])

      write!(dir, "domain.json", dashboard([growing]))
      write!(dir, "beam.json", dashboard([growing]))
      File.write!(Path.join(dir, "outbox.json"), Dashboards.render(PromExFixture.Outbox, :outbox))

      assert Dashboards.form_violations(PromExFixture.Outbox, dir) == [
               %{dashboard: "beam.json", panel: "Up", rule: :state_timeline, labels: ["type"]},
               %{dashboard: "domain.json", panel: "Up", rule: :state_timeline, labels: ["type"]}
             ]
    end

    test "каталога нет — ArgumentError" do
      assert_raise ArgumentError, ~r/^Core.PromEx.Dashboards.form_violations\/3: каталог дашбордов не найден: /, fn ->
        Dashboards.form_violations(PromExFixture.Outbox, "no/such/dir")
      end
    end
  end

  describe "сверка метрик" do
    test "необъявленная метрика — нарушение с дашбордом, панелью и метрикой" do
      queue = panel("stat", "Queue", [target(~s(my_app_prom_ex_outbox_queue_typo{status="new"}), "queue")])

      error =
        assert_raise Dashboards.FormError, fn ->
          Dashboards.assert_form!(PromExFixture.Outbox, {"outbox.json", dashboard([queue])})
        end

      assert error.violations == [
               %{
                 dashboard: "outbox.json",
                 panel: "Queue",
                 rule: :undeclared_metric,
                 metric: "my_app_prom_ex_outbox_queue_typo"
               }
             ]

      assert Exception.message(error) =~ "outbox.json: Queue — undeclared_metric (my_app_prom_ex_outbox_queue_typo)"
    end

    test "дашборд плагина, которого нет в plugins/0, пропускается" do
      jobs = panel("stat", "Jobs", [target("my_app_prom_ex_oban_queue_length_count", "jobs")])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"oban.json", dashboard([jobs])}) == []
    end

    test "непонятная форма PromQL — нарушение, а не пропуск" do
      bare = panel("stat", "Queue", [target("sum(my_app_prom_ex_outbox_queue_count)", "queue")])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"outbox.json", dashboard([bare])}) == [
               %{
                 dashboard: "outbox.json",
                 panel: "Queue",
                 rule: :query_form,
                 expr: "sum(my_app_prom_ex_outbox_queue_count)"
               }
             ]
    end

    test "чужой или опечатанный префикс — непонятная форма, а не пропуск" do
      foreign = panel("stat", "Queue", [target("sum(foreign_prom_ex_outbox_queue_count)", "queue")])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"outbox.json", dashboard([foreign])}) == [
               %{
                 dashboard: "outbox.json",
                 panel: "Queue",
                 rule: :query_form,
                 expr: "sum(foreign_prom_ex_outbox_queue_count)"
               }
             ]
    end

    test "__name__=~: каждая альтернатива сверяется с объявлениями" do
      declared =
        panel("stat", "Queue", [
          target(
            ~s({__name__=~"my_app_prom_ex_outbox_queue_count|my_app_prom_ex_outbox_queue_oldest_age_seconds"}),
            "queue"
          )
        ])

      typo =
        panel("stat", "Typo", [
          target(~s({__name__=~"my_app_prom_ex_outbox_queue_count|my_app_prom_ex_outbox_queue_typo"}), "queue")
        ])

      assert Dashboards.form_violations(PromExFixture.Outbox, {"outbox.json", dashboard([declared])}) == []

      assert Dashboards.form_violations(PromExFixture.Outbox, {"outbox.json", dashboard([typo])}) == [
               %{
                 dashboard: "outbox.json",
                 panel: "Typo",
                 rule: :undeclared_metric,
                 metric: "my_app_prom_ex_outbox_queue_typo"
               }
             ]
    end

    test "регулярка счётчиков сбоев сбора сверяется с объявлениями" do
      collect = ~s({__name__=~"my_app_prom_ex_.+_collect_errors_total"})
      declared = panel("stat", "Collect errors", [target(collect, "errors")])

      assert Dashboards.form_violations(PromExFixture.Runtime, {"workers.json", dashboard([declared])}) == []

      legacy = panel("stat", "Collect errors", [target(~s({__name__=~"legacy_.+_collect_errors_total"}), "errors")])

      assert Dashboards.form_violations(PromExFixture.Runtime, {"workers.json", dashboard([legacy])}) == [
               %{
                 dashboard: "workers.json",
                 panel: "Collect errors",
                 rule: :undeclared_metric,
                 metric: "legacy_.+_collect_errors_total"
               }
             ]
    end

    test "label_values сверяется с объявлениями, непонятный вызов — нарушение" do
      declared = variable("projection", "label_values(custom_es_projection_cycles_total, projection)")
      typo = variable("projection", "label_values(custom_es_projection_typo, projection)")
      broken = variable("projection", "label_values()")

      assert Dashboards.form_violations(PromExFixture.EsCache, {"es.json", dashboard([], [declared])}) == []

      assert Dashboards.form_violations(PromExFixture.EsCache, {"es.json", dashboard([], [typo])}) == [
               %{
                 dashboard: "es.json",
                 panel: "$projection",
                 rule: :undeclared_metric,
                 metric: "custom_es_projection_typo"
               }
             ]

      assert Dashboards.form_violations(PromExFixture.EsCache, {"es.json", dashboard([], [broken])}) == [
               %{
                 dashboard: "es.json",
                 panel: "$projection",
                 rule: :query_form,
                 expr: "label_values()"
               }
             ]
    end

    test "сверка идёт с опциями плагина из plugins/0" do
      dashboard = Jason.decode!(Dashboards.render(PromExFixture.Custom, :outbox))

      assert Dashboards.assert_form!(PromExFixture.Custom, {"outbox.json", dashboard}) == :ok
    end
  end

  describe "assert_form!/3" do
    test "норма — :ok" do
      assert Dashboards.assert_form!(PromExFixture.Outbox, {"d.json", dashboard([])}) == :ok
    end

    test "нарушения — исключение с перечнем: дашборд, панель, правило, метки" do
      growing = panel("state-timeline", "Up", [target("my_app_prom_ex_workers_up", "{{component}}")])
      unnamed = panel("stat", "Unnamed", [%{"expr" => "max(my_app_prom_ex_workers_up)"}])

      error =
        assert_raise Dashboards.FormError, fn ->
          Dashboards.assert_form!(PromExFixture.Outbox, {"d.json", dashboard([growing, unnamed])})
        end

      assert Exception.message(error) =~ "«Форма панелей»"
      assert Exception.message(error) =~ "d.json: Up — state_timeline (component): state-timeline"
      assert Exception.message(error) =~ "d.json: Unnamed — summary_legend: сводка"
    end
  end

  describe "stale/2" do
    @describetag :tmp_dir

    test "выгрузка совпадает с рендером — нарушений нет", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "outbox.json"), Dashboards.render(PromExFixture.Outbox, :outbox))

      assert Dashboards.stale(PromExFixture.Outbox, dir) == []
    end

    test "переформатированная выгрузка — не расхождение", %{tmp_dir: dir} do
      json = Jason.encode!(Jason.decode!(Dashboards.render(PromExFixture.Outbox, :outbox)))
      File.write!(Path.join(dir, "outbox.json"), json <> "\n")

      assert Dashboards.stale(PromExFixture.Outbox, dir) == []
    end

    test "ручная правка — нарушение с именем файла", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      dashboard = Dashboards.render(PromExFixture.Outbox, :outbox) |> Jason.decode!()
      File.write!(file, Jason.encode!(%{dashboard | "title" => "Outbox (правка)"}))

      assert Dashboards.stale(PromExFixture.Outbox, dir) == [%{file: file, dashboard: :outbox}]
    end

    test "старый порог — нарушение", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      json = Dashboards.render(PromExFixture.Outbox, :outbox)
      File.write!(file, String.replace(json, ~r/("value": )500\b/, "\\g{1}400"))

      assert Dashboards.stale(PromExFixture.Outbox, dir) == [%{file: file, dashboard: :outbox}]
    end

    test "выгрузка другого otp_app — нарушение", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      File.write!(file, Dashboards.render(PromExFixture.OtherApp, :outbox))

      assert Dashboards.stale(PromExFixture.Outbox, dir) == [%{file: file, dashboard: :outbox}]
    end

    test "выгрузка до смены app_title — нарушение, повторная выгрузка — нет", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      File.write!(file, Dashboards.render(PromExFixture.Outbox, :outbox))

      assert Dashboards.stale(PromExFixture.AppTitle, dir) == [%{file: file, dashboard: :outbox}]

      File.write!(file, Dashboards.render(PromExFixture.AppTitle, :outbox))

      assert Dashboards.stale(PromExFixture.AppTitle, dir) == []
    end

    test "невалидный JSON на месте выгрузки — нарушение", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      File.write!(file, "{")

      assert Dashboards.stale(PromExFixture.Outbox, dir) == [%{file: file, dashboard: :outbox}]
    end

    test "каталога нет — ArgumentError", %{tmp_dir: dir} do
      assert_raise ArgumentError, ~r/^Core.PromEx.Dashboards.stale\/2: каталог дашбордов не найден: ".*missing"$/, fn ->
        Dashboards.stale(PromExFixture.Outbox, Path.join(dir, "missing"))
      end
    end

    test "штатные выгрузки проверяются, доменные — нет", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "beam.json"), Dashboards.render(PromExFixture.Outbox, :beam))
      File.write!(Path.join(dir, "orders.json"), "{")

      assert Dashboards.stale(PromExFixture.Outbox, dir) == []

      File.write!(Path.join(dir, "beam.json"), ~s({"title": "MyApp - BEAM"}))

      assert Dashboards.stale(PromExFixture.Outbox, dir) == [
               %{file: Path.join(dir, "beam.json"), dashboard: :beam}
             ]
    end
  end

  describe "assert_fresh!/2" do
    @describetag :tmp_dir

    test "свежие выгрузки — :ok", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "outbox.json"), Dashboards.render(PromExFixture.Outbox, :outbox))

      assert Dashboards.assert_fresh!(PromExFixture.Outbox, dir) == :ok
    end

    test "расхождение — исключение с файлом и командой переэкспорта", %{tmp_dir: dir} do
      file = Path.join(dir, "outbox.json")
      File.write!(file, Dashboards.render(PromExFixture.Tuned, :outbox))

      error = assert_raise Dashboards.Stale, fn -> Dashboards.assert_fresh!(PromExFixture.Outbox, dir) end

      assert error.message =~ file
      assert error.message =~ "mix core.dashboards.export --module Core.PromExFixture.Outbox --dashboard outbox"
    end
  end

  describe "surplus/2" do
    @describetag :tmp_dir

    test "выгрузка вне набора — лишняя", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "outbox.json"), Dashboards.render(PromExFixture.Outbox, :outbox))
      File.write!(Path.join(dir, "beam.json"), Dashboards.render(PromExFixture.Outbox, :beam))
      File.write!(Path.join(dir, "kafka.json"), "{}")

      assert Dashboards.surplus(PromExFixture.Outbox, dir) == [
               %{file: Path.join(dir, "kafka.json"), dashboard: :kafka}
             ]
    end

    test "выгрузка штатного дашборда без плагина — лишняя", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "ecto.json"), "{}")

      assert Dashboards.surplus(PromExFixture.Outbox, dir) == [
               %{file: Path.join(dir, "ecto.json"), dashboard: :ecto}
             ]
    end

    test "доменный файл и дашборд из набора без файла — не лишние", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "orders.json"), "{}")

      assert Dashboards.surplus(PromExFixture.Outbox, dir) == []
    end

    test "каталога нет — ArgumentError", %{tmp_dir: dir} do
      assert_raise ArgumentError, ~r/^Core.PromEx.Dashboards.surplus\/2: каталог дашбордов не найден: /, fn ->
        Dashboards.surplus(PromExFixture.Outbox, Path.join(dir, "missing"))
      end
    end
  end

  describe "assert_no_surplus!/2" do
    @describetag :tmp_dir

    test "норма — :ok", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "outbox.json"), Dashboards.render(PromExFixture.Outbox, :outbox))

      assert Dashboards.assert_no_surplus!(PromExFixture.Outbox, dir) == :ok
    end

    test "лишняя выгрузка — Surplus с файлом и дашбордом", %{tmp_dir: dir} do
      file = Path.join(dir, "kafka.json")
      File.write!(file, "{}")

      error = assert_raise Dashboards.Surplus, fn -> Dashboards.assert_no_surplus!(PromExFixture.Outbox, dir) end

      assert error.message =~ file
      assert error.message =~ "kafka"
    end
  end

  describe "render/2 — workers" do
    test "процессы и сбои сбора всех плагинов, памяти контейнера нет" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :workers) |> Jason.decode!()
      exprs = exprs(dashboard)

      assert dashboard["title"] == "MyApp - Workers"
      assert Enum.any?(exprs, &(&1 =~ "my_app_prom_ex_workers_up{"))
      assert Enum.any?(exprs, &(&1 =~ ~s({__name__=~"my_app_prom_ex_.+_collect_errors_total")))
      refute Enum.any?(exprs, &(&1 =~ "cgroup_memory_"))
      assert Enum.find(dashboard["panels"], &(&1["title"] == "Container memory (anon)")) == nil
    end

    test "шаблон сбоев сбора — из dashboard_assigns/0" do
      dashboard = Dashboards.render(PromExFixture.Runtime, :workers) |> Jason.decode!()

      assert Enum.any?(exprs(dashboard), &(&1 =~ ~s({__name__=~"legacy_.+_collect_errors_total")))
    end
  end

  describe "render/2 — container" do
    test "память контейнера — stat anon с порогами и график current/anon/limit" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :container) |> Jason.decode!()
      exprs = exprs(dashboard)

      assert dashboard["title"] == "MyApp - Container"
      assert dashboard["tags"] == ["PromEx", "Container", "my_app"]
      assert Enum.any?(exprs, &(&1 =~ "my_app_prom_ex_cgroup_memory_anon_bytes{"))
      assert thresholds(dashboard, "Container memory (anon)") == [500_000_000, 1_000_000_000]
      assert variable_names(dashboard) == ~w(job instance)
    end

    test "пороги памяти и префикс cgroup — из dashboard_assigns/0 и plugins/0" do
      dashboard = Dashboards.render(PromExFixture.Runtime, :container) |> Jason.decode!()
      exprs = exprs(dashboard)

      assert thresholds(dashboard, "Container memory (anon)") == [2_000_000_000, 4_000_000_000]
      assert Enum.any?(exprs, &(&1 =~ "custom_cgroup_memory_anon_bytes{"))
      refute Enum.any?(exprs, &(&1 =~ "my_app_prom_ex_cgroup_"))
    end
  end

  describe "render/2 — mq" do
    test "возраст неподтверждённого сообщения — панель на reader_pending_age_seconds" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :mq) |> Jason.decode!()
      panel = Enum.find(dashboard["panels"], &(&1["title"] == "Reader pending age"))
      [target] = panel["targets"]

      assert panel["type"] == "timeseries"
      assert panel["fieldConfig"]["defaults"]["unit"] == "s"
      assert target["expr"] =~ "max by (component, topic) (my_app_prom_ex_mq_reader_pending_age_seconds{"
      assert target["expr"] =~ ~s(component=~"$component")
      assert target["expr"] =~ ~s(topic=~"$topic")
    end
  end

  describe "render/2 — es: Personal" do
    test "секция Personal — вызовы хранилища, исходы расшифровки и p95" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :es) |> Jason.decode!()
      exprs = exprs(dashboard)

      assert Enum.any?(exprs, &(&1 =~ "sum by (op, result) (rate(my_app_prom_ex_es_personal_call_total{"))
      assert Enum.any?(exprs, &(&1 =~ "sum by (outcome) (rate(my_app_prom_ex_es_personal_open_total{"))

      assert Enum.any?(
               exprs,
               &(&1 =~
                   "histogram_quantile(0.95, sum by (le, op) (rate(" <>
                     "my_app_prom_ex_es_personal_call_duration_milliseconds_bucket{")
             )

      assert unit(dashboard, "Key store call duration p95") == "ms"

      panel = Enum.find(dashboard["panels"], &(&1["title"] == "Key store call duration p95"))
      assert Enum.map(panel["targets"], & &1["legendFormat"]) == ["{{op}}"]
    end
  end

  describe "render/2 — external" do
    test "система — переменная дашборда, а не литерал" do
      dashboard = Dashboards.render(PromExFixture.Outbox, :external) |> Jason.decode!()
      exprs = exprs(dashboard)
      system = Enum.find(dashboard["templating"]["list"], &(&1["name"] == "system"))

      assert dashboard["title"] == "MyApp - External"
      assert exprs != []
      assert Enum.all?(exprs, &(&1 =~ ~s(system=~"$system")))
      refute Enum.any?(exprs, &(&1 =~ ~s(system=")))
      assert system["query"] =~ "label_values(my_app_prom_ex_external_call_total{"

      assert Map.take(system, ~w(multi includeAll allValue)) == %{
               "multi" => true,
               "includeAll" => true,
               "allValue" => ".*"
             }
    end

    test "префикс и единица длительности — из опций плагина в plugins/0" do
      dashboard = Jason.decode!(Dashboards.render(PromExFixture.Runtime, :external))
      exprs = exprs(dashboard)

      assert Enum.all?(exprs, &(&1 =~ "custom_external_call_"))
      assert Enum.any?(exprs, &(&1 =~ "custom_external_call_duration_seconds_bucket"))
      assert duration_units(dashboard) == ["s", "s"]
      assert duration_units(Jason.decode!(Dashboards.render(PromExFixture.Outbox, :external))) == ["ms", "ms"]
    end
  end

  # ---

  defp panels(dashboard), do: Enum.flat_map(dashboard["panels"], &[&1 | Map.get(&1, "panels", [])])

  defp exprs(dashboard) do
    for panel <- dashboard["panels"], target <- Map.get(panel, "targets", []), do: target["expr"]
  end

  defp thresholds(dashboard, title, type \\ "stat") do
    %{"fieldConfig" => %{"defaults" => %{"thresholds" => %{"steps" => steps}}}} =
      Enum.find(dashboard["panels"], &(&1["title"] == title and &1["type"] == type))

    for %{"value" => value} <- steps, value != nil, do: value
  end

  defp duration_units(dashboard) do
    for panel <- dashboard["panels"],
        Enum.any?(Map.get(panel, "targets", []), &(&1["expr"] =~ "_duration_")),
        do: panel["fieldConfig"]["defaults"]["unit"]
  end

  defp unit(dashboard, title) do
    %{"fieldConfig" => %{"defaults" => %{"unit" => unit}}} = Enum.find(dashboard["panels"], &(&1["title"] == title))
    unit
  end

  defp variable_names(dashboard), do: for(variable <- dashboard["templating"]["list"], do: variable["name"])

  defp datasources(dashboard) do
    panels = for panel <- dashboard["panels"], panel["type"] != "row", do: panel["datasource"]
    panels ++ for variable <- dashboard["templating"]["list"], do: variable["datasource"]
  end

  defp violations(dashboard, opts \\ []),
    do: Dashboards.form_violations(PromExFixture.Outbox, {"d.json", dashboard}, opts)

  defp violation(panel, rule, labels), do: %{dashboard: "d.json", panel: panel, rule: rule, labels: labels}

  defp dashboard(panels, variables \\ []), do: %{"panels" => panels, "templating" => %{"list" => variables}}

  defp panel(type, title, targets, options \\ %{}),
    do: %{"type" => type, "title" => title, "targets" => targets, "options" => options}

  defp target(expr, format), do: %{"expr" => expr, "legendFormat" => format}

  defp write!(dir, file, dashboard), do: File.write!(Path.join(dir, file), Jason.encode!(dashboard))

  defp variable(name), do: %{"name" => name, "multi" => true, "includeAll" => true, "allValue" => ".*"}

  defp variable(name, query), do: Map.put(variable(name), "query", query)
end
