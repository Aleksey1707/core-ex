defmodule Project.Infra.DAO.Migrations.CreateEsKeyReservations do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Es.KeyReservation.Migration
  defdelegate down, to: Core.Es.KeyReservation.Migration
end
