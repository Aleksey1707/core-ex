defmodule Core.MixProject do
  use Mix.Project

  @version "0.19.0-rc.4"

  def project do
    [
      app: :core,
      version: @version,
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      dialyzer: [plt_add_apps: [:mix], ignore_warnings: "dialyzer.ignore.exs"],
      # Адаптеры брокеров и Cachex компилируются условно (см. deps): без клиента модуля нет,
      # и ссылка на него из безусловного модуля — не ошибка, а осознанный no-op.
      elixirc_options: [
        no_warn_undefined: [
          Core.Cache.ReadRepo.Cachex,
          Core.Mq.Stream.Reader,
          Core.Mq.Kafka.Writer,
          Core.Mq.Kafka.Reader
        ]
      ],
      description: "Shared-фундамент приложений: Prim, Codec, Repo, Es, Outbox, MQ, PubSub",
      docs: docs()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Хранилище
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:decimal, "~> 2.0 or ~> 3.0"},
      {:jason, "~> 1.2"},
      {:uuid, "~> 1.1"},
      {:uuid_v7, "~> 0.6.0"},
      # Владение остановленным временем теста потребителя (`Core.Clock.Test`, ADR-0083)
      {:nimble_ownership, "~> 1.0"},
      # Схема опций функции (`Core.Options`, ADR-0086)
      {:nimble_options, "~> 1.1"},
      # Наблюдаемость
      {:telemetry, "~> 1.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:prom_ex, "~> 1.11"},
      # Штатные плагины PromEx: без живой зависимости их объявления метрик — заглушка,
      # и стандартный дашборд phoenix/oban проверялся бы вслепую.
      {:phoenix, "~> 1.7", only: :test, runtime: false},
      {:oban, "~> 2.10", only: :test, runtime: false},
      # Пропагация трейса. Без SDK у потребителя вызовы API — no-op,
      # экспортёров и коллекторов зависимость не тянет.
      {:opentelemetry_api, "~> 1.4"},
      # SDK — только тестам библиотеки: у потребителя он свой (см. README).
      {:opentelemetry, "~> 1.5", only: :test},
      # HTTP-приёмник тестового режима Sentry (`Sentry.Test.setup_sentry/1`)
      {:bypass, "~> 2.1", only: :test},
      # Брокеры: клиенты опциональны — адаптер компилируется только у тех
      # потребителей, кто объявил соответствующий клиент у себя (см. README).
      {:rabbitmq_stream, "~> 0.4.2", optional: true},
      {:brod, "~> 4.7", optional: true},
      # Кеш read-модели: фасад `Core.Cache.ReadRepo` компилируется и без клиента
      {:cachex, "~> 4.1", optional: true},
      # OpenAPI-схемы wire: порождаются у потребителя, у которого зависимость есть (ADR-0064)
      {:open_api_spex, "~> 3.21", optional: true},
      # Служба учёта ошибок: отчёт о критической ошибке собирается у потребителя с Sentry (ADR-0071)
      {:sentry, "~> 14.0", optional: true},
      # Криптография
      {:argon2_elixir, "~> 4.1"},
      {:fernetex, "~> 0.5"},
      {:plug_crypto, "~> 2.2"},
      # Нужен prom_ex: он компилирует `PromEx.Plug` безусловно, хотя plug у него optional
      {:plug, "~> 1.20"},
      # Транзитивная зависимость prom_ex; тот же override, что у потребителей
      {:hackney, "~> 4.9", override: true},
      #
      # База часовых поясов нужна только тестам библиотеки: потребитель выбирает
      # реализацию `config :elixir, :time_zone_database` сам.
      {:tzdata, github: "lau/tzdata", only: [:dev, :test]},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp aliases do
    [
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "CHANGELOG.md"],
      source_ref: "v#{@version}"
    ]
  end
end
