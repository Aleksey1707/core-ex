defmodule Core.LabelsBrokenFixture do
  @moduledoc """
  Сломанный набор ратчета полноты подписей (`Core.Labels.CompletenessCase`): событие без названия с
  нагрузкой без решения по полям, Enum без подписей, id без вида, вариант семейства без решения по
  полям, Prim-вариант без вида и со своим видом, скрытое поле-семейство и семейство без плагина;
  автор без вида id — у событий кодека `Event.Codec`, автор-ссылка на запись и автор только id — по
  событию в своём кодеке.
  """

  alias Core.EventFixture.ActorID
  alias Core.EventFixture.AggID

  defmodule Kind do
    @moduledoc """
    Вид без подписей значений.

    | Значение | Описание |
    |---|---|
    | `:plain` | обычный |
    | `:rare` | редкий |
    """

    use Core.Enum,
      name: "Вид",
      values: ~w(plain rare)a
  end

  defmodule Mark do
    @moduledoc "Метка — семейство вариантов."

    defmodule Bare do
      @moduledoc "Вариант без решения по полям."

      use Core.Struct,
        fields: [note: [type: :string]]
    end

    defmodule Skewed do
      @moduledoc "Вариант с решением по полям: дискриминатор `kind` — видимое поле."

      use Core.Struct,
        fields: [
          size: [type: :integer],
          color: [type: :string],
          kind: [type: :string, default: "skewed"]
        ]

      use Core.Labels.Fields,
        labels: [
          size: "Размер",
          color: "Цвет",
          kind: "Вид"
        ]
    end

    use Core.Union,
      variants: [
        {Core.LabelsBrokenFixture.Mark.Bare, [kind: :bare]},
        {Core.LabelsBrokenFixture.Mark.Skewed, [kind: "skewed"]}
      ]
  end

  defmodule Mark.Codec do
    @moduledoc "Варианты метки: форма без обёртки, дискриминатор `kind`."

    use Core.Codec.Plugin,
      union: Core.LabelsBrokenFixture.Mark
  end

  defmodule Contact do
    @moduledoc "Семейство Prim-вариантов: у одного вида нет, у другого он свой."

    defmodule Silent do
      @moduledoc "Вариант-Prim без вида: UUID без `Core.Labels.ID` и `Core.Labels.Text`."

      use Core.Prim.UUID,
        name: "Тихий",
        version: 7
    end

    defmodule Own do
      @moduledoc "Вариант-Prim со своим видом: в сведениях вида у него нет."

      use Core.Prim.String,
        name: "Свой",
        min_len: 1,
        max_len: 8,
        kind: :label
    end

    use Core.Union,
      variants: [
        {Core.LabelsBrokenFixture.Contact.Silent, "silent"},
        {Core.LabelsBrokenFixture.Contact.Own, "own"}
      ]
  end

  defmodule Contact.Codec do
    @moduledoc "Варианты способа связи: форма без обёртки, тег адреса."

    use Core.Codec.Plugin,
      union: Core.LabelsBrokenFixture.Contact
  end

  defmodule Loose do
    @moduledoc "Семейство без плагина: его вариантов ратчет не знает."
  end

  defmodule Event do
    @moduledoc false

    defmodule Family do
      @moduledoc "Семейство событий кодека `Event.Codec`: объявлено раньше событий, вложенных в `Event`."

      use Core.Es.Event.Family,
        aggregate: Core.LabelsBrokenFixture,
        aggregate_id: AggID,
        by: ActorID,
        codec: Core.LabelsBrokenFixture.Event.Codec

      @type t :: struct()
    end

    defmodule ByRefFamily do
      @moduledoc "Семейство события с автором-ссылкой на запись."

      use Core.Es.Event.Family,
        aggregate: Core.LabelsBrokenFixture,
        aggregate_id: AggID,
        by: Core.LabelsFixture.ItemID,
        codec: Core.LabelsBrokenFixture.Event.ByRef.Codec

      @type t :: struct()
    end

    defmodule ByIDFamily do
      @moduledoc "Семейство события с автором без резолвера."

      use Core.Es.Event.Family,
        aggregate: Core.LabelsBrokenFixture,
        aggregate_id: AggID,
        by: Core.LabelsFixture.SnapshotID,
        codec: Core.LabelsBrokenFixture.Event.ByID.Codec

      @type t :: struct()
    end

    defmodule Unlabelled do
      @moduledoc "Событие без названия: нагрузка без решения по полям."

      defmodule Payload do
        @moduledoc "Нагрузка без подписей."

        use Core.Es.Event.Payload,
          fields: [note: [type: :string]]
      end

      use Core.Es.Event,
        family: Family,
        payload: Payload
    end

    defmodule Marked do
      @moduledoc "Событие с названием и пробелами в нагрузке."

      alias Core.LabelsBrokenFixture

      defmodule Payload do
        @moduledoc "Нагрузка с Enum без подписей, id без вида и семействами; Enum и id и в множестве и словаре."

        use Core.Es.Event.Payload,
          fields: [
            kind: [enum: LabelsBrokenFixture.Kind],
            kinds: [list: [enum: LabelsBrokenFixture.Kind]],
            kind_set: [set: [enum: LabelsBrokenFixture.Kind]],
            refs: [map: [key: [enum: LabelsBrokenFixture.Kind], value: [prim: Core.LabelsFixture.BareID]]],
            ref: [prim: Core.LabelsFixture.BareID],
            item: [prim: Core.LabelsFixture.ItemID],
            mark: [union: LabelsBrokenFixture.Mark, personal: false],
            contact: [union: LabelsBrokenFixture.Contact, personal: false, optional: true],
            hidden_contact: [union: LabelsBrokenFixture.Contact, personal: false, optional: true],
            loose: [union: LabelsBrokenFixture.Loose, personal: false, optional: true]
          ]

        use Core.Labels.Fields,
          labels: [
            kind: "Вид",
            kinds: "Виды",
            kind_set: "Набор видов",
            refs: "Ссылки по виду",
            ref: "Ссылка",
            item: "Позиция",
            mark: "Метка",
            contact: "Связь",
            hidden_contact: :hidden,
            loose: "Свободное"
          ]
      end

      use Core.Es.Event,
        family: Family,
        payload: Payload

      use Core.Labels.Event,
        title: "Метка поставлена"
    end

    defmodule ByRef do
      @moduledoc "Событие от записи: автор — ссылка `kind: :ref`, а не учётная запись."

      use Core.Es.Event,
        family: ByRefFamily,
        payload: nil

      use Core.Labels.Event,
        title: "Отмечено записью"
    end

    defmodule ByID do
      @moduledoc "Событие от автора `kind: :id`: резолвера нет, имени человеку не называют."

      use Core.Es.Event,
        family: ByIDFamily,
        payload: nil

      use Core.Labels.Event,
        title: "Отмечено без имени"
    end
  end

  defmodule Event.Codec do
    @moduledoc "Кодек сломанного набора."

    alias Core.LabelsBrokenFixture.Event

    @tag_by_mod %{
      Event.Unlabelled => "labels_broken.unlabelled",
      Event.Marked => "labels_broken.marked"
    }

    use Core.Es.Event.Codec,
      family: Event.Family,
      type: "labels_broken",
      tags: @tag_by_mod
  end

  defmodule Event.ByRef.Codec do
    @moduledoc "Кодек события с автором-ссылкой на запись."

    alias Core.LabelsBrokenFixture.Event

    @tag_by_mod %{Event.ByRef => "labels_broken_by_ref.marked"}

    use Core.Es.Event.Codec,
      family: Event.ByRefFamily,
      type: "labels_broken_by_ref",
      tags: @tag_by_mod
  end

  defmodule Event.ByID.Codec do
    @moduledoc "Кодек события с автором без резолвера."

    alias Core.LabelsBrokenFixture.Event

    @tag_by_mod %{Event.ByID => "labels_broken_by_id.marked"}

    use Core.Es.Event.Codec,
      family: Event.ByIDFamily,
      type: "labels_broken_by_id",
      tags: @tag_by_mod
  end
end
