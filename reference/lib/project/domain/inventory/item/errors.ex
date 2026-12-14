defmodule Project.Domain.Inventory.Item.Errors do
  @moduledoc "Каталог ошибок репозитория позиции."

  alias Core.Error

  require Error

  @ns :inventory

  @doc "Пространство кодов ошибок контекста."
  @spec ns() :: atom()

  def ns, do: @ns

  @doc "Доменная ошибка каталога; `message` заменяет текст по умолчанию."
  @spec domain(module(), atom(), term()) :: Error.t()
  @spec domain(module(), atom(), term(), String.t() | nil) :: Error.t()

  def domain(module, code, detail, message \\ nil)

  def domain(module, :not_found = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Позиция не найдена", detail: detail)

  def domain(module, :version_mismatch = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Версия позиции не совпадает", detail: detail)

  def domain(module, :incomplete_result = code, detail, message),
    do:
      Error.domain(module, code: code, ns: @ns, message: message || "Не удалось прочитать все позиции", detail: detail)

  def domain(module, :no_ids = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Список идентификаторов пуст", detail: detail)
end
