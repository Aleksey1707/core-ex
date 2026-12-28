defmodule Project.Domain.Inventory.Item.SchemaTest do
  @moduledoc "Каноническая `Item.Schema` и общие `Item.Specs` — одни для write и read."

  use ExUnit.Case,
    async: true

  alias Project.Domain.Inventory.Item

  test "write и read используют каноническую Schema и общие Specs" do
    assert elem(Item.Repo.Pg.__constraint_errors__(), 0) == Item.Schema
    assert elem(Item.ReadRepo.Pg.__constraint_errors__(), 0) == Item.Schema
    refute Code.ensure_loaded?(Item.Repo.Pg.Specs)
    refute Code.ensure_loaded?(Item.ReadRepo.Pg.Specs)

    assert %Ecto.Query{from: %{source: {"inventory_items", Item.Schema}}} =
             Item.Specs.base_query()
  end
end
