defmodule Project.Domain.Orders.Order.ProjectionCaseTest do
  @moduledoc "read-модель `order_list`: `clear/0` чистит всё, что пишет `project/1`."

  use Core.Es.ProjectionCase,
    projection: Project.Domain.Orders.Order.Projection,
    async: false
end
