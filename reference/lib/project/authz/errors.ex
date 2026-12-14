defmodule Project.Authz.Errors do
  @moduledoc "Каталог отказов порта проверки доступа."

  alias Core.Error

  require Error

  @ns :authz

  @doc "Пространство кодов ошибок порта."
  @spec ns() :: atom()

  def ns, do: @ns

  @doc "Доменная ошибка каталога; `message` заменяет текст по умолчанию."
  @spec domain(module(), atom(), term()) :: Error.t()
  @spec domain(module(), atom(), term(), String.t() | nil) :: Error.t()

  def domain(module, code, detail, message \\ nil)

  def domain(module, :access_denied = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Доступ запрещён", detail: detail)

  def domain(module, :unauthorized = code, detail, message),
    do: Error.domain(module, code: code, ns: @ns, message: message || "Учётная запись не авторизована", detail: detail)
end
