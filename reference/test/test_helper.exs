alias Project.Infra.DAO

# Приложение поднимает дерево само: `--no-start` в alias `mix test` оставляет старт здесь.
# Отметки `enabled: false` дерева проекций и процесса заказа ставятся их элементами; без старта
# приложения `await: :inline` и `Order.Process.execute/6` не работают.
:ok = Core.Clock.Test.start()
{:ok, _apps} = Application.ensure_all_started(:project_app)

Ecto.Adapters.SQL.Sandbox.mode(DAO, :manual)

ExUnit.start(exclude: [:rabbit_stream, :kafka])
