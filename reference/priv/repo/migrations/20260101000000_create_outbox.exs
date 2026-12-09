defmodule Project.Infra.DAO.Migrations.CreateOutbox do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Outbox.Migration
  defdelegate down, to: Core.Outbox.Migration
end
