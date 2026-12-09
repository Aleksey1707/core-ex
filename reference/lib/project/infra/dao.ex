defmodule Project.Infra.DAO do
  @moduledoc """
  Единственный Ecto-репозиторий reference-приложения.

  `use Core.DAO`, а не `use Ecto.Repo`: после commit должны выполняться эталон `Repo.Sc`
  и wake поллера outbox.
  """

  use Core.DAO,
    otp_app: :project_app,
    adapter: Ecto.Adapters.Postgres
end
