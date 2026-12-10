defmodule ProjectApp.PromEx.Caches do
  @moduledoc """
  Провайдер размеров кешей для плагина `Core.Cache.PromEx`.

  Список — `caches/0` объявлений контекстов, метка — `inspect(cache)`: та же строка, что в
  событиях обращений фасада (`Core.Cache.Telemetry.emit_request/2`). Недоступный кеш
  пропускается: гейдж уходит в stale, а не в ноль.
  """

  @doc "Размеры кешей контекстов в форме `sizes:` плагина `Core.Cache.PromEx`."
  @spec sizes() :: [%{cache: String.t(), size: non_neg_integer()}]

  def sizes do
    for context <- ProjectApp.contexts(),
        cache <- context.caches(),
        {:ok, size} <- [Cachex.size(cache)],
        do: %{cache: inspect(cache), size: size}
  end
end
