defmodule ProjectTest.DataCase do
  @moduledoc """
  Setup для тестов на Postgres: Ecto Sandbox поверх `Project.Infra.DAO`.

  Библиотечный `Core.DataCase` привязан к `Core.TestRepo`, поэтому у приложения свой case.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias Project.Infra.DAO

      import Ecto.Query
      import ProjectTest.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Project.Infra.DAO, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end
end
