defmodule Consumer.Domain.Sales.Account.ContextKey.CurrentUser do
  @moduledoc """
  Текущий пользователь фикстуры — аксессор ключа `:current_user_id`.
  """

  use Core.Context.Accessor,
    key: :current_user_id,
    type: Consumer.Domain.Sales.Account.ID
end
