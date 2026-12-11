defmodule ProjectIngest.Errors do
  @moduledoc """
  Каталог ошибок разбора формата внешней системы.

  Ошибка входа не принадлежит каталогу агрегата: неразбираемую запись агрегат не видел, и её исход —
  `{:reject, error}` в DLQ входа. Запись не разобрана, когда поле отсутствует или не проходит
  доменный Prim. Текст и detail не повторяют тело источника: в нём могут быть персональные данные.
  """

  alias Core.Error

  require Error

  @ns :ingest

  @doc "Пространство кодов ошибок входа."
  @spec ns() :: atom()

  def ns, do: @ns

  @doc "Доменная ошибка каталога; `message` заменяет текст по умолчанию."
  @spec domain(module(), atom(), term()) :: Error.t()
  @spec domain(module(), atom(), term(), String.t() | nil) :: Error.t()

  def domain(module, code, detail, message \\ nil)

  def domain(module, :invalid_record = code, detail, message),
    do: domain_error(module, code, detail, message || "Запись источника не разобрана")

  def domain(module, :unknown_format = code, detail, message),
    do: domain_error(module, code, detail, message || "Формат сообщения источника не распознан")

  # ---

  defp domain_error(module, code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message, detail: detail)
end
