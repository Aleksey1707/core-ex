defmodule Project.Domain.Orders.Index.ProjectionCaseTest do
  @moduledoc "read-модель `order_index`: `clear/0` чистит всё, что пишет `project/1`."

  use Core.Es.ProjectionCase,
    projection: Project.Domain.Orders.Index.Projection,
    async: false
end
