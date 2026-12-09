defmodule Project.Codec.Internal do
  @moduledoc "Entity-фасад внутреннего wire."

  use Core.Codec.Facade,
    prim: Project.Codec.Prim.Internal,
    plugins: Project.Codec.plugins()
end
