defmodule ProjectApp.MixProject do
  use Mix.Project

  def project do
    [
      app: :project,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      compilers: [:boundary] ++ Mix.compilers(),
      # Версии — из lock библиотеки: свой lock не дрейфует.
      lockfile: "../mix.lock",
      aliases: aliases(),
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {ProjectApp.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:check), do: ["lib", "test/support"]
  defp elixirc_paths(:stream), do: ["lib", "test/support"]
  defp elixirc_paths(:kafka), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test --no-start"]
    ]
  end

  defp deps do
    [
      {:core, path: ".."},
      {:boundary, "~> 0.10", runtime: false},
      # Обычная зависимость профиля app-es: кеш read-модели `Index`.
      {:cachex, "~> 4.1"},
      {:hackney, "~> 4.9", override: true},
      {:jason, "~> 1.2"},
      # Только tagged-прогоны: в `:check`/`:test` клиентов нет, и это остаётся проверкой
      # сборки без optional-зависимостей библиотеки.
      {:rabbitmq_stream, "~> 0.4.2", only: :stream},
      {:brod, "~> 4.7", only: :kafka}
    ]
  end
end
