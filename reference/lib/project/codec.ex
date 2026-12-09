defmodule Project.Codec do
  @moduledoc """
  Граница кодека: Prim-профили и entity-фасады.

  Реестр плагинов склеивается из оглавлений контекстов; `Core.Outbox.Codec` идёт первым.
  Оглавления контекстов кодек читает на компиляции, поэтому `check: [out: false]`: обратная
  ссылка контекста на фасад — только рантаймная, через `Core.Config.codec/0`.
  """

  use Boundary,
    check: [out: false],
    exports: [External, Internal, Prim.External, Prim.Internal]

  defmodule Prim.Internal do
    @moduledoc "Внутренний wire: БД и outbox."

    use Core.Codec,
      uuid: :full,
      datetime: :datetime,
      datetime_tz: "Etc/UTC",
      date: :date,
      decimal: :decimal
  end

  defmodule Prim.External do
    @moduledoc "Внешний wire: API."

    use Core.Codec,
      uuid: :hex,
      datetime: :iso8601,
      datetime_tz: :app,
      date: :iso8601,
      decimal: :string
  end

  @doc "Оглавления контекстов в порядке склейки реестра плагинов."
  @spec contexts() :: [module()]

  def contexts, do: [Project.Domain.Inventory, Project.Domain.Orders]

  @doc "Плагины entity-фасадов: инфраструктура outbox и все контексты."
  @spec plugins() :: [module()]

  def plugins, do: [Core.Outbox.Codec | Enum.flat_map(contexts(), & &1.codec_plugins())]
end
