defmodule Project.Domain.Inventory.Item.Errors do
  @moduledoc "Каталог ошибок репозитория позиции."

  alias Core.Error

  require Error

  @doc "Пространство кодов ошибок контекста."
  @spec ns() :: atom()

  def ns, do: :inventory

  @doc "Позиция не найдена."
  @spec domain(module(), :not_found, term()) :: Error.t()

  def domain(module, :not_found = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Позиция не найдена", detail: detail)

  @spec domain(module(), :version_mismatch, term()) :: Error.t()

  def domain(module, :version_mismatch = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Версия позиции не совпадает", detail: detail)

  @spec domain(module(), :incomplete_result, term()) :: Error.t()

  def domain(module, :incomplete_result = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Не удалось прочитать все позиции", detail: detail)

  @spec domain(module(), :no_ids, term()) :: Error.t()

  def domain(module, :no_ids = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Список идентификаторов пуст", detail: detail)
end
