defmodule Consumer.Domain.Sales.Order.Client.Usecases do
  @moduledoc "Типовые вызовы генерируемых функций заказа и его репозитория: предупреждений быть не должно."

  alias Consumer.Domain.Sales.Order
  alias Core.Context
  alias Core.Es

  require Core.Config

  @repo Core.Config.repo!(Order.Repo)

  def place(%Order.ID{} = id, %Order.Cmd.Place{} = command, %Context{} = context) do
    Es.Transact.run(fn ->
      with {:ok, {events, _order}} <-
             @repo.get_decision(id, :current, context, &Order.execute(&1, command)),
           do: @repo.append(events, context)
    end)
  end

  def status_label(%Order{} = order), do: Order.Status.label(Order.status(order))
end
