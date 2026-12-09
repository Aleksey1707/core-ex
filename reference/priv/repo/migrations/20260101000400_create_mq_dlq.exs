defmodule Project.Infra.DAO.Migrations.CreateMqDlq do
  @moduledoc false
  use Ecto.Migration

  defdelegate up, to: Core.Mq.Dlq.Migration
  defdelegate down, to: Core.Mq.Dlq.Migration
end
