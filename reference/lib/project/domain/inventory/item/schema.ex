defmodule Project.Domain.Inventory.Item.Schema do
  @moduledoc "Каноническая Ecto-схема таблицы `inventory_items`: общая для write- и read-пути."

  use Ecto.Schema

  import Ecto.Changeset

  alias Core.Config
  alias Core.Version
  alias Project.Domain.Inventory.Item

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "inventory_items" do
    field :name, :string
    field :status, :string
    field :version, :integer
  end

  use Core.Repo.Pg.Schema,
    entity: Item,
    id: Item.ID

  @doc "Доменная позиция из строки БД."
  @spec to_entity(t()) :: Core.Result.t(Item.t())

  def to_entity(%__MODULE__{} = row) do
    with {:ok, id} <- Item.ID.new(row.id),
         {:ok, name} <- Item.Name.new(row.name),
         {:ok, version} <- Version.new(row.version),
         {:ok, status} <- Item.Status.cast(row.status) do
      {:ok, %Item{id: id, name: name, version: version, status: status}}
    end
  end

  @doc "Доменная позиция → map для changeset."
  @spec to_model(Item.t()) :: Core.Result.t(map())

  def to_model(%Item{} = item) do
    dumped = Config.codec().dump(item)

    {:ok,
     %{
       id: dumped["id"],
       name: dumped["name"],
       status: Atom.to_string(dumped["status"]),
       version: dumped["version"]
     }}
  end

  @doc "Changeset записи позиции."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()

  def changeset(schema, attrs) do
    schema
    |> cast(attrs, ~w(id name status version)a)
    |> validate_required(~w(id name status version)a)
  end
end
