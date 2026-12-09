defmodule Project.Codec.External do
  @moduledoc "Entity-фасад внешнего wire."

  use Core.Codec.Facade,
    prim: Project.Codec.Prim.External,
    plugins: Project.Codec.plugins()
end
