defmodule Project.Domain.Inventory do
  @moduledoc """
  Склад: state-stored позиции без событий.

  Профиль `app-crud`: агрегат `Item` хранится generic-репозиторием `Core.Repo.Pg` через
  каноническую схему `Item.Schema` над своей таблицей; write- и read-репозитории делят её и
  `Item.Specs`, проекций и процессов нет.
  """

  @doc "Плагины кодека контекста; склеивает их `Project.Codec.plugins/0`."
  @spec codec_plugins() :: [module()]

  def codec_plugins, do: [Project.Domain.Inventory.Item.Codec, Project.Domain.Inventory.Item.View.Codec]

  @doc "Пространства разрешений контекста; склеивает их `ProjectApp.authz_ns/0`."
  @spec authz_ns() :: [{atom(), {String.t(), [atom()]}}]

  def authz_ns, do: []
end
