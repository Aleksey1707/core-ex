defmodule Core.StructFixture do
  @moduledoc false

  # Структуры живут здесь, а не в тест-файле: `@type t` проверяется по байткоду
  # (`Code.Typespec.fetch_types/1`), а он есть только у модулей, скомпилированных в ebin.

  defmodule Errors do
    @moduledoc false

    alias Core.Error

    require Error

    @ns :struct_fixture

    @doc "Пространство ошибок фикстуры."
    @spec ns() :: atom()

    def ns, do: @ns

    @doc "Доменная ошибка проверки фикстуры по коду."
    @spec domain(module(), atom(), term()) :: Error.t()

    def domain(module, code, detail)

    def domain(module, :inverted = code, detail),
      do: domain_error(module, code, detail, "Начало позже конца")

    def domain(module, :from = code, detail),
      do: domain_error(module, code, detail, "Начало позже конца")

    def domain(module, :to = code, detail),
      do: domain_error(module, code, detail, "Конец раньше начала")

    def domain(module, :invalid = code, detail),
      do: domain_error(module, code, detail, "Границы не сходятся")

    def domain(module, :alive = code, detail),
      do: domain_error(module, code, detail, "Значение не уничтожено")

    def domain(module, :open = code, detail),
      do: domain_error(module, code, detail, "ПДн открыто")

    @doc "Несколько независимых нарушений проверки диапазона."
    @spec many(module(), [Error.t()]) :: Error.t()

    def many(module, errors),
      do: Error.many(module, code: :invalid, ns: @ns, message: "Границы не сходятся", errors: errors)

    # ---

    defp domain_error(module, code, detail, message),
      do: Error.domain(module, code: code, ns: @ns, message: message, detail: detail)
  end

  defmodule Name do
    @moduledoc false

    use Core.Prim.String,
      name: "Название",
      min_len: 1,
      max_len: 50
  end

  defmodule Status do
    @moduledoc """
    Статус фикстуры

    | Значение | Описание |
    |---|---|
    | `:new` | создан |
    | `:done` | завершён |
    """

    use Core.Enum,
      name: "Статус",
      values: ~w(new done)a
  end

  defmodule Point do
    @moduledoc false

    use Core.Struct,
      fields: [x: [type: :integer]]
  end

  defmodule Shape do
    @moduledoc false
  end

  defmodule Wide do
    @moduledoc false

    use Core.Struct,
      fields: [
        name: [prim: Name],
        note: [prim: Name, optional: true],
        status: [enum: Status],
        point: [entity: Point],
        shape: [union: Shape],
        tags: [list: [prim: Name]],
        matrix: [list: [list: [type: :integer]]],
        roles: [set: [prim: Name]],
        grid: [set: [set: [type: :integer]], optional: true],
        stock: [map: [key: [prim: Name], value: [type: :integer]]],
        by_status: [
          map: [key: [enum: Status], value: [map: [key: [type: :string], value: [type: :integer]]]],
          optional: true
        ],
        count: [type: :non_neg_integer],
        title: [type: :string],
        attrs: [type: :map, optional: true]
      ]
  end

  defmodule Recipient do
    @moduledoc false

    use Core.Struct,
      fields: [phone: [prim: Name, personal: true], label: [prim: Name]]
  end

  defmodule Personal do
    @moduledoc false

    use Core.Struct,
      fields: [
        holder: [prim: Name, personal: true],
        phone: [prim: Name, optional: true, personal: true],
        point: [entity: Point, personal: true],
        recipients: [list: [entity: Recipient]],
        names: [list: [prim: Name, personal: true]],
        matrix: [list: [list: [prim: Name, personal: true]]],
        tags: [list: [prim: Name], personal: true],
        roles: [set: [prim: Core.PrimFixture.Personal]],
        by_key: [map: [key: [type: :string, personal: true], value: [prim: Name]]],
        by_id: [map: [key: [type: :string], value: [prim: Name, personal: true]]],
        open: [prim: Name]
      ]
  end

  defmodule Contact do
    @moduledoc false

    use Core.Struct,
      fields: [
        phone: [prim: Core.PrimFixture.Personal],
        phones: [list: [prim: Core.PrimFixture.Personal]]
      ]
  end

  defmodule Inspectable do
    @moduledoc false

    use Core.Struct,
      fields: [
        holder: [prim: Name],
        secret: [prim: Core.PrimFixture.Personal],
        tags: [list: [prim: Core.PrimFixture.Personal]],
        step: [entity: Recipient],
        sealed: [entity: Point, personal: true]
      ]
  end

  defmodule Command do
    @moduledoc false

    use Core.Es.Cmd

    use Core.Struct,
      fields: [
        name: [prim: Core.PrimFixture.Personal],
        by: [prim: Core.EsFixture.UserID],
        at: [prim: Core.Es.Event.At]
      ]
  end

  defmodule TypedCommand do
    @moduledoc false

    use Core.Es.Cmd

    use Core.Struct,
      fields: [
        value: [typespec: atom(), default: :ok],
        by: [prim: Core.EsFixture.UserID],
        at: [prim: Core.Es.Event.At]
      ]
  end

  defmodule PlainCommand do
    @moduledoc false

    use Core.Es.Cmd

    use Core.Struct,
      fields: [
        name: [type: :string],
        by: [prim: Core.EsFixture.UserID],
        at: [prim: Core.Es.Event.At]
      ]
  end

  defmodule Events do
    @moduledoc false

    use Core.Struct,
      fields: [name: [prim: Name]],
      events: Core.EventFixture.Event
  end

  defmodule Defaults do
    @moduledoc false

    use Core.Struct,
      fields: [
        count: [type: :integer, default: 0],
        note: [prim: Name, optional: true, default: nil]
      ]
  end

  defmodule Typed do
    @moduledoc false

    alias Core.StructFixture.Name

    @type state :: :online | :offline

    @state :online

    use Core.Struct,
      fields: [
        state: [typespec: state(), default: @state],
        name: [typespec: Name.t(), default: Name.new!("склад")],
        pair: [typespec: {atom(), integer()}, default: {:ok, 1}],
        note: [typespec: term(), optional: true, default: nil]
      ]
  end

  defmodule TypedPersonal do
    @moduledoc false

    use Core.Struct,
      fields: [
        holder: [prim: Core.PrimFixture.Personal, personal: true],
        state: [typespec: atom(), optional: true, default: nil]
      ]
  end

  defmodule Nested do
    @moduledoc false

    defmodule Title do
      @moduledoc false

      use Core.Prim.String,
        name: "Заголовок",
        min_len: 1,
        max_len: 50
    end

    use Core.Struct,
      fields: [title: [prim: Title]]
  end

  defmodule Interval do
    @moduledoc false

    alias Core.StructFixture.Errors

    use Core.Struct,
      fields: [from: [type: :integer], to: [type: :integer]],
      validate: true

    def validate(%__MODULE__{from: from, to: to}) when from <= to, do: :ok

    def validate(%__MODULE__{from: from, to: to}),
      do: {:error, Errors.domain(__MODULE__, :inverted, %{from: from, to: to})}
  end

  defmodule Window do
    @moduledoc false

    alias Core.StructFixture.Errors

    use Core.Struct,
      fields: [from: [type: :integer], to: [type: :integer]],
      validate: :check_order

    defp check_order(%__MODULE__{from: from, to: to}) when from <= to, do: :ok

    defp check_order(%__MODULE__{from: from, to: to}) do
      errors = [
        Errors.domain(__MODULE__, :from, %{from: from}),
        Errors.domain(__MODULE__, :to, %{to: to})
      ]

      {:error, Errors.many(__MODULE__, errors)}
    end
  end

  defmodule BadReturn do
    @moduledoc false

    use Core.Struct,
      fields: [value: [type: :integer]],
      validate: true

    def validate(_value), do: :bad
  end

  defmodule PersonalValidated do
    @moduledoc false

    alias Core.StructFixture.Errors

    use Core.Struct,
      fields: [email: [prim: Core.PrimFixture.Personal, personal: true]],
      validate: true

    def validate(%__MODULE__{email: %Core.Es.Personal.Destroyed{}}), do: :ok

    def validate(%__MODULE__{}),
      do: {:error, Errors.domain(__MODULE__, :alive, nil)}
  end

  defmodule Guarded do
    @moduledoc false

    alias Core.StructFixture.Errors

    use Core.Struct,
      fields: [phone: [prim: Name, personal: true]],
      validate: true

    def validate(%__MODULE__{phone: %Core.Es.Personal.Destroyed{}}), do: :ok

    def validate(%__MODULE__{phone: phone}),
      do: {:error, Errors.domain(__MODULE__, :open, %{phone: Core.Prim.unwrap(phone)})}
  end
end
