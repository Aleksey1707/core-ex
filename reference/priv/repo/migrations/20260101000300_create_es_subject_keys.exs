defmodule Project.Infra.DAO.Migrations.CreateEsSubjectKeys do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Es.Personal.KeyStore.Migration
  defdelegate down, to: Core.Es.Personal.KeyStore.Migration
end
