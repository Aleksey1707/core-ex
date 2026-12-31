alias Consumer.Domain.Sales.Account

defmodule Account.Current do
  @moduledoc """
  Текущий пользователь фикстуры — аксессор ключа `:current_user_id`.
  """

  use Core.Context.Accessor,
    key: :current_user_id,
    type: Account.ID
end
