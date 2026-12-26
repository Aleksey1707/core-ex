defmodule Consumer.Domain.Sales.Account.Names.ReadRepo do
  @moduledoc """
  Экспортированный узкий read-репозиторий счёта: имена пачкой по id для словаря ссылок.

  Read-модель без таблицы: реализация `.Pg` собирает представления по write-репозиторию счёта.
  """

  alias Consumer.Domain.Sales.Account
  alias Consumer.Domain.Sales.Account.Names.View

  use Core.Repo,
    only: [:get_many],
    view: View,
    id: Account.ID
end
