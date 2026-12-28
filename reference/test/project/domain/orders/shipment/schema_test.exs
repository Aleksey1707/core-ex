defmodule Project.Domain.Orders.Shipment.SchemaTest do
  @moduledoc "Каноническая `Shipment.Schema` и общие `Shipment.Specs` — одни для write и read."

  use ExUnit.Case,
    async: true

  alias Project.Domain.Orders.Shipment

  test "write и read используют каноническую Schema и общие Specs" do
    assert elem(Shipment.Repo.Pg.__constraint_errors__(), 0) == Shipment.Schema
    assert elem(Shipment.ReadRepo.Pg.__constraint_errors__(), 0) == Shipment.Schema
    refute Code.ensure_loaded?(Shipment.Repo.Pg.Specs)
    refute Code.ensure_loaded?(Shipment.ReadRepo.Pg.Specs)

    assert %Ecto.Query{from: %{source: {"order_shipments", Shipment.Schema}}} =
             Shipment.Specs.base_query()
  end
end
