defmodule Project.Domain.Orders.Errors do
  @moduledoc "Каталог ошибок агрегатов заказов и отгрузок."

  alias Core.Error

  require Error

  @doc "Пространство кодов ошибок контекста."
  @spec ns() :: atom()

  def ns, do: :orders

  @doc "Агрегат не найден."
  @spec domain(module(), :not_found, term()) :: Error.t()

  def domain(module, :not_found = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Запись не найдена", detail: detail)

  @spec domain(module(), :already_exists, term()) :: Error.t()

  def domain(module, :already_exists = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Запись уже заведена", detail: detail)

  @spec domain(module(), :version_mismatch, term()) :: Error.t()

  def domain(module, :version_mismatch = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Версия записи не совпадает", detail: detail)

  @spec domain(module(), :incomplete_result, term()) :: Error.t()

  def domain(module, :incomplete_result = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Не удалось прочитать все записи", detail: detail)

  @spec domain(module(), :no_ids, term()) :: Error.t()

  def domain(module, :no_ids = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Список идентификаторов пуст", detail: detail)
end
