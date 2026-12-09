defmodule Project.Infra.DAO.Migrations.CreateEsEvents do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Es.Migration
  defdelegate down, to: Core.Es.Migration
end
