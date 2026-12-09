defmodule ProjectIngest.Errors do
  @moduledoc """
  Каталог ошибок разбора формата внешней системы.

  Ошибка входа не принадлежит каталогу агрегата: неразбираемую запись агрегат не видел, и её исход —
  `{:reject, error}` в DLQ входа. Текст и detail не повторяют тело источника: в нём могут быть
  персональные данные.
  """

  alias Core.Error

  require Error

  @doc "Пространство кодов ошибок входа."
  @spec ns() :: atom()

  def ns, do: :ingest

  @doc "Запись источника не разобрана: поле отсутствует или не проходит доменный Prim."
  @spec domain(module(), :invalid_record, term()) :: Error.t()

  def domain(module, :invalid_record = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Запись источника не разобрана", detail: detail)

  @spec domain(module(), :unknown_format, term()) :: Error.t()

  def domain(module, :unknown_format = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Формат сообщения источника не распознан", detail: detail)
end
