defmodule Project.ContextFactory do
  @moduledoc "Фабрика `Core.Context` reference-приложения: модель прав и пользователь не заведены."

  use Boundary,
    deps: []

  @doc "Контекст фоновой работы от системной учётной записи."
  @spec system() :: Core.Context.t()

  def system, do: Core.Context.new()
end
