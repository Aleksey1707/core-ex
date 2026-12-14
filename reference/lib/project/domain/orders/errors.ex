defmodule Project.Domain.Orders.Errors do
  @moduledoc "Каталог ошибок агрегатов заказов и отгрузок."

  alias Core.Error

  require Error

  @ns :orders

  @doc "Пространство кодов ошибок контекста."
  @spec ns() :: atom()

  def ns, do: @ns

  @doc "Доменная ошибка каталога; `message` заменяет текст по умолчанию."
  @spec domain(module(), atom(), term()) :: Error.t()
  @spec domain(module(), atom(), term(), String.t() | nil) :: Error.t()

  def domain(module, code, detail, message \\ nil)

  def domain(module, :not_found = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Запись не найдена", detail: detail)

  def domain(module, :already_exists = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Запись уже заведена", detail: detail)

  def domain(module, :version_mismatch = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Версия записи не совпадает", detail: detail)

  def domain(module, :incomplete_result = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Не удалось прочитать все записи", detail: detail)

  def domain(module, :no_ids = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Список идентификаторов пуст", detail: detail)
end
