defmodule Project.Domain.Inventory.Item do
  @moduledoc """
  Позиция склада — state-stored агрегат без событий.

  Причина заведения без событий: карточка позиции — текущее состояние, отдельной ценности
  у истории изменений нет. Агрегат пишется generic-репозиторием `Core.Repo.Pg`, а не
  `StateStored`: событий и outbox у него нет.
  """

  alias Core.Version
  alias Project.Domain.Inventory.Item.{ID, Name, Status}

  use Core.Struct,
    fields: [
      id: [prim: ID],
      version: [prim: Version],
      name: [prim: Name],
      status: [enum: Status]
    ]

  @doc "Завести позицию: первый id, версия 1, статус `:active`."
  @spec new(Name.t()) :: t()

  def new(%Name{} = name) do
    %__MODULE__{id: ID.new(), version: Version.new(), name: name, status: :active}
  end

  @doc "Переименовать позицию; версия увеличивается для оптимистичной блокировки."
  @spec rename(t(), Name.t()) :: t()

  def rename(%__MODULE__{} = item, %Name{} = name),
    do: %{item | name: name, version: Version.next(item.version)}
end
