defmodule Project.Domain.Orders.Index.CacheTest do
  @moduledoc """
  Кеш read-модели `Index`: фасад `.Cached` отдаёт снимок, инвалидатор по записи outbox
  снимает его не раньше проекции, и следующее чтение видит свежую строку.

  Дерево кеша поднято приложением; инвалидатор в тестовой конфигурации выключен подчинённым
  тумблером, доставку гонит `Core.Outbox.Test.drain/2` — тот же обработчик, что работает в проде.
  """

  use ProjectTest.DataCase,
    async: false

  import ProjectTest.Fixtures

  alias Core.Outbox.Test, as: OutboxTest
  alias Core.Version
  alias Project.Domain.Orders.Order
  alias Project.Domain.Orders.Index
  alias Project.Infra.DAO

  require Core.Config

  @cache Index.ReadRepo.Cached
  @read_repo Core.Config.repo!(Index.ReadRepo)

  setup do
    handler = "order-index-cache-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler,
        Core.Telemetry.event([:cache, :request]),
        &__MODULE__.handle_request/4,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    :ok = @cache.invalidate_all()
  end

  @doc false
  @spec handle_request([atom()], map(), map(), pid()) :: :ok

  def handle_request(_event, _measurements, metadata, pid) do
    send(pid, {:cache_request, metadata.result})
  end

  test "промах → попадание → команда → старое значение → drain → свежее" do
    context = Project.ContextFactory.system()
    id = Order.ID.new()

    assert @read_repo == @cache

    assert {:ok, {:projected, ^id, %Version{value: 1}}} =
             Order.Client.Usecases.place(id, order_item("Виджет"), context, wait: 5_000)

    assert :ok = Index.Projection.await(Order, id, 5_000)

    assert {:ok, %Index.View{item: "Виджет", version: 1, status: "placed"}} =
             @cache.get(id, :current, context)

    assert_receive {:cache_request, :miss}

    assert {:ok, %Index.View{item: "Виджет", status: "placed"}} = @cache.get(id, :current, context)
    assert_receive {:cache_request, :hit}

    # ItemChanged меняет позицию и версию, но не сбрасывает статус, записанный read-моделью.
    id_binary = Ecto.UUID.dump!(Core.Prim.unwrap(id))

    %{num_rows: 1} =
      DAO.query!("UPDATE order_index SET status = 'confirmed' WHERE id = $1", [id_binary])

    :ok = @cache.invalidate_all()

    assert {:ok, %Index.View{item: "Виджет", status: "confirmed"}} = @cache.get(id, :current, context)
    assert_receive {:cache_request, :miss}

    assert {:ok, {:projected, ^id, %Version{value: 2}}} =
             Order.Client.Usecases.change_item(id, order_item("Гаджет"), context, wait: 5_000)

    assert {:ok, %Index.View{item: "Виджет", version: 1, status: "confirmed"}} =
             @cache.get(id, :current, context)

    :ok = OutboxTest.drain(invalidator_subscribers(), context_factory: &Project.ContextFactory.system/0)

    assert OutboxTest.dead_letters(self()) == []

    assert {:ok, %Index.View{item: "Гаджет", version: 2, status: "confirmed"}} =
             @cache.get(id, :current, context)
  end

  defp invalidator_subscribers do
    Enum.map(Index.ReadRepo.Invalidator.topics(), fn {topic, _opts} ->
      [
        name: Index.ReadRepo.Invalidator,
        topic: topic,
        from_message: &Index.ReadRepo.Invalidator.from_message/1,
        on_message: &Index.ReadRepo.Invalidator.on_message/3
      ]
    end)
  end
end
