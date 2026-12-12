defmodule Core.Cache do
  @moduledoc """
  Подсистема кеша read-модели: проверка optional-клиента `:cachex`.

  Клиент объявлен в библиотеке `optional: true`, как клиенты брокеров
  (`docs/rules/10-architecture.md`). Модуль, который зовёт Cachex напрямую,
  `Core.Cache.ReadRepo.Cachex`, собран только у потребителя с клиентом в `deps`; стабильная
  точка входа `Core.Cache.ReadRepo.Cache` без клиента отдаёт `{:error, :unavailable}`.

  Фасад кеша — `use Core.Cache.ReadRepo`; конфигурация — `config :project, <ReadRepo>.Cached,
  store: ..., ttl_ms: ...` (читает `Core.Config.cache!/1`).
  """

  alias Core.Helper.OptionalClient

  @doc """
  Проверить, что клиент `:cachex` присутствует и адаптер собран с ним.

  Звать из `start/2` приложения-потребителя или из дерева кеша на старте: проблема всплывает
  понятной ошибкой, а не `UndefinedFunctionError` на первом чтении. Различает два случая:
  клиента нет в сборке вовсе, и клиент есть, но библиотека была собрана без него и не
  пересобрана.
  """
  @spec ensure_available!() :: :ok

  def ensure_available! do
    OptionalClient.ensure_available!(
      label: "Core.Cache",
      client: Cachex,
      adapter: Core.Cache.ReadRepo.Cachex,
      dep: :cachex,
      requirement: "~> 4.1"
    )
  end
end
