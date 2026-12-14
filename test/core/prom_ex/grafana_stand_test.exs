defmodule Core.PromEx.GrafanaStandTest do
  @moduledoc """
  Дымовой тест штатных дашбордов на стенде `deploy/infra/monitoring.yml`.

  Grafana принимает каждую выгрузку через HTTP API, а Prometheus разбирает каждый запрос панели.
  Наличие серий не проверяется: данные панелей появляются только у живого приложения, на стенде
  эмиттера метрик нет. Запуск — `make test-grafana`; тег `:grafana` исключён из обычного прогона.
  """

  use ExUnit.Case,
    async: false

  @moduletag :grafana
  @moduletag timeout: 180_000

  alias Core.PromEx.Dashboards
  alias Core.PromExFixture

  @datasource "prometheus"
  @up_timeout 60_000

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:inets)

    prometheus = System.get_env("PROMETHEUS_URL", "http://localhost:9090")
    grafana = System.get_env("GRAFANA_URL", "http://localhost:3000")

    await_up!("Prometheus", prometheus <> "/-/healthy")
    await_up!("Grafana", grafana <> "/api/health")
    create_datasource!(grafana, prometheus)

    {:ok, prometheus_url: prometheus, grafana_url: grafana}
  end

  test "Grafana принимает каждый штатный дашборд", %{grafana_url: grafana} do
    failures =
      for name <- Dashboards.defaults(PromExFixture.Standard),
          dashboard = dashboard(name),
          result = upload(grafana, dashboard),
          not accepted?(result),
          do: "#{name}.json — Grafana ответила #{inspect(result)}"

    assert failures == [], Enum.join(["дашборды не приняты:", "" | failures], "\n")
  end

  test "Prometheus разбирает каждый запрос панели штатного дашборда", %{prometheus_url: prometheus} do
    failures =
      for name <- Dashboards.defaults(PromExFixture.Standard),
          dashboard = dashboard(name),
          panel <- panels(dashboard),
          target <- Map.get(panel, "targets") || [],
          expr = Map.get(target, "expr"),
          is_binary(expr),
          result = query(prometheus, expr),
          not parsed?(result),
          do: "#{name}.json — #{panel["title"]}: #{expr}\n  #{inspect(result)}"

    assert failures == [], Enum.join(["PromQL не разобран:", "" | failures], "\n")
  end

  # ===== стенд =====

  defp await_up!(name, url), do: await_up!(name, url, now() + @up_timeout)

  defp await_up!(name, url, deadline) do
    case http(:get, url) do
      {200, _body} ->
        :ok

      other ->
        if now() >= deadline do
          flunk("#{name} на #{url} не поднялся за #{@up_timeout} мс: #{inspect(other)}")
        else
          Process.sleep(500)
          await_up!(name, url, deadline)
        end
    end
  end

  defp create_datasource!(grafana, prometheus) do
    body = %{
      name: "Prometheus",
      type: "prometheus",
      uid: @datasource,
      url: prometheus,
      access: "proxy",
      isDefault: true
    }

    case http(:post, grafana <> "/api/datasources", body) do
      {200, _body} -> :ok
      # datasource уже создан прошлым прогоном
      {409, _body} -> :ok
      other -> flunk("Grafana не создала datasource Prometheus: #{inspect(other)}")
    end
  end

  # ===== Grafana =====

  defp upload(grafana, dashboard) do
    dashboard =
      dashboard
      |> Map.drop(["version"])
      |> Map.put("id", nil)

    body = %{
      dashboard: dashboard,
      overwrite: true,
      message: "core: smoke test штатных дашбордов"
    }

    http(:post, grafana <> "/api/dashboards/db", body)
  end

  defp accepted?({200, %{"status" => "success"}}), do: true
  defp accepted?(_result), do: false

  defp dashboard(name) do
    PromExFixture.Standard
    |> Dashboards.render(name)
    |> Jason.decode!()
  end

  # ===== Prometheus =====

  defp query(prometheus, expr) do
    body = URI.encode_query([{"query", promql(expr)}])
    http(:post, prometheus <> "/api/v1/query", body, "application/x-www-form-urlencoded")
  end

  defp parsed?({200, %{"status" => "success"}}), do: true
  defp parsed?(_result), do: false

  # Переменные шаблона Grafana: интервалы PromQL — 1m, метки-фильтры — любое значение.
  defp promql(expr) do
    expr
    |> then(&Regex.replace(~r/\$(__rate_interval|__interval|interval)\b/, &1, "1m"))
    |> then(&Regex.replace(~r/\$[A-Za-z_][A-Za-z0-9_]*/, &1, ".*"))
  end

  # ===== HTTP =====

  defp http(method, url, body \\ nil, content_type \\ "application/json")
  defp http(:get, url, _body, _content_type), do: request(:get, url, nil)
  defp http(:post, url, body, content_type), do: request(:post, url, encode(body, content_type), content_type)

  defp encode(body, "application/json") when is_map(body), do: Jason.encode!(body)
  defp encode(body, _content_type), do: body

  defp request(method, url, body, content_type \\ "application/json") do
    headers = Enum.map(auth(), fn {key, value} -> {String.to_charlist(key), String.to_charlist(value)} end)
    url = String.to_charlist(url)

    request =
      case method do
        :get -> {url, headers}
        :post -> {url, headers, String.to_charlist(content_type), body}
      end

    case :httpc.request(method, request, [timeout: 10_000, connect_timeout: 5_000], body_format: :binary) do
      {:ok, {{_version, status, _reason}, _headers, response}} -> {status, decode(response)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp auth do
    user = System.get_env("GRAFANA_ADMIN_USER", "admin")
    password = System.get_env("GRAFANA_ADMIN_PASSWORD", "admin")
    [{"authorization", "Basic " <> Base.encode64(user <> ":" <> password)}]
  end

  defp decode(""), do: nil

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _reason} -> body
    end
  end

  # ===== панели =====

  defp panels(dashboard) do
    Enum.flat_map(Map.get(dashboard, "panels") || [], &[&1 | panels(&1)])
  end

  defp now, do: System.monotonic_time(:millisecond)
end
