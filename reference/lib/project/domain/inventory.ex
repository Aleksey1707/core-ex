defmodule Project.Domain.Inventory do
  @moduledoc """
  Склад: state-stored позиции без событий.

  Профиль `app-crud`: агрегат `Item` хранится generic-репозиторием `Core.Repo.Pg`,
  читается собственной read-схемой над своей таблицей, проекций и процессов нет.
  """

  use Boundary,
    deps: [Project.Authz, Project.Codec, Project.Infra],
    exports: [
      Item.Client.Usecases,
      Item.ID,
      Item.Name,
      Item.Status,
      Item.View,
      Item.View.Codec,
      Item.Codec,
      Supervision
    ]

  @doc "Плагины кодека контекста; склеивает их `Project.Codec.plugins/0`."
  @spec codec_plugins() :: [module()]

  def codec_plugins, do: [Project.Domain.Inventory.Item.Codec, Project.Domain.Inventory.Item.View.Codec]

  @doc "Пространства разрешений контекста; склеивает их `ProjectApp.authz_namespaces/0`."
  @spec authz_namespaces() :: [{atom(), {String.t(), [atom()]}}]

  def authz_namespaces, do: []
end
