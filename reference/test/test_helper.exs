alias Project.Infra.DAO

{:ok, _pid} = DAO.start_link()

:ok = Core.Clock.Test.start()

Ecto.Adapters.SQL.Sandbox.mode(DAO, :manual)

ExUnit.start(exclude: [:rabbit_stream, :kafka])
