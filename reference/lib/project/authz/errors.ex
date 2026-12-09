defmodule Project.Authz.Errors do
  @moduledoc "Каталог отказов порта проверки доступа."

  alias Core.Error

  require Error

  @doc "Пространство кодов ошибок порта."
  @spec ns() :: atom()

  def ns, do: :authz

  @doc "Нет права на операцию пространства."
  @spec domain(module(), :access_denied, term()) :: Error.t()

  def domain(module, :access_denied = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Доступ запрещён", detail: detail)

  @spec domain(module(), :unauthorized, term()) :: Error.t()

  def domain(module, :unauthorized = code, detail),
    do: Error.domain(module, code: code, ns: ns(), message: "Учётная запись не авторизована", detail: detail)
end
