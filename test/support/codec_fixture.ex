defmodule Core.CodecFixture do
  @moduledoc """
  Codec-профили и entity-фасады для тестов библиотеки.

  Повторяют роль, которую в приложении-потребителе играют `Project.Codec.*`:
  Prim-профили задают wire-форматы примитивов, фасады добавляют плагины сущностей.
  Доменных плагинов у библиотеки нет: в списке — `Core.Outbox.Codec`, без которого
  `Outbox.Repo.Pg.Schema` не смог бы писать и читать записи очереди, и кодеки событий
  агрегатов тестов: `Core.EventFixture.Event.Codec`, `Core.EsFixture.Account.Event.Codec`,
  `Core.DerivedFixture.Event.Codec`, `Core.WebEventFixture.Event.Codec` и `Core.LabelsFixture.Event.Codec`
  с плагинами нагрузки `Core.LabelsFixture.Shape.Codec`, `Core.LabelsFixture.Contact.Codec`,
  `Core.LabelsFixture.Codec` и `Core.LabelsFixture.Event.Limited.Codec`, `Core.LabelsFixture.Event.ContactFamily.Codec`,
  сломанный агрегат проверок ПДн `Core.PersonalBrokenFixture.Event.Codec`
  с плагином `Core.PersonalBrokenFixture.Contact.Codec`.
  """

  defmodule Prim.Internal do
    @moduledoc "Dump/load Prim для БД / MQ / outbox."

    use Core.Codec,
      uuid: :full,
      datetime: :datetime,
      datetime_tz: "Etc/UTC",
      date: :date,
      decimal: :decimal
  end

  defmodule Prim.External do
    @moduledoc "Dump/load Prim для HTTP JSON."

    use Core.Codec,
      uuid: :hex,
      datetime: :iso8601,
      datetime_tz: :app,
      date: :iso8601,
      decimal: :string
  end

  @plugins [
    Core.Outbox.Codec,
    Core.EventFixture.Event.Codec,
    Core.EsFixture.Account.Event.Codec,
    Core.DerivedFixture.Event.Codec,
    Core.DerivedFixture.Mark.Codec,
    Core.DerivedFixture.Place.Codec,
    Core.WebEventFixture.Event.Codec,
    Core.LabelsFixture.Event.Codec,
    Core.LabelsFixture.Event.ContactFamily.Codec,
    Core.LabelsFixture.Shape.Codec,
    Core.LabelsFixture.Contact.Codec,
    Core.LabelsFixture.Codec,
    Core.LabelsFixture.Event.Limited.Codec,
    Core.PersonalBrokenFixture.Contact.Codec,
    Core.PersonalBrokenFixture.Leak.Codec,
    Core.PersonalBrokenFixture.Event.Codec,
    Core.EsFixture.Itinerary.Event.Codec,
    Core.EsFixture.Itinerary.Step.Codec,
    Core.StateStoredFixture.Profile.Codec
  ]

  @doc "Плагины entity-фасадов."
  @spec plugins() :: [module()]

  def plugins, do: @plugins
end
