defmodule Core.Codec do
  @moduledoc """
  Билдер профилей сериализации доменных Prim.

  Приоритет dump: `dump(%Mod{})` → `dump_kind(prim, kind)` → builtin по kind.
  Приоритет load: `load(mod, raw)` → `load_kind(mod, raw, kind)` → builtin → `mod.new/1`.

  Kind `:composite` (`Prim.Compose`): dump → `dump(value)` (рекурсия до leaf);
  load → `load(base, raw)` + `mod.new(inner)`. Wire-формат совпадает с базовым Prim.

  Профиль влияет только на dump. Load формат-агностичен: приведение делает `cast`
  примитива (`Prim.UUID` — full/hex/urn, `Prim.DateTime` — `%DateTime{}` и ISO8601,
  `Prim.Decimal` — struct/int/float/string). Симметрия dump↔load не гарантируется.

  Опции datetime разделены на две оси: `datetime:` — форма (`:datetime` → `%DateTime{}`,
  `:iso8601` → строка), `datetime_tz:` — `:keep`, `:app` (tz приложения из
  `Core.Config.tz/0`, резолв в рантайме) или IANA-зона для `shift_zone!/2`.

  Опция `date:` — форма даты без времени (`:date` → `%Date{}`, `:iso8601` → строка);
  необязательна, по умолчанию `:date`.

  Значение **без** Prim-обёртки (read-модели, `<Aggregate>.View.Codec`) приводится к своему
  Prim функцией `coerce/2`, после чего дампится обычным `dump/1`: отдельного raw-пути,
  который мог бы разойтись с Prim-путём, у профиля нет. Обёртка для потребителей —
  `Core.Codec.Helper.dump_raw/3`.

  Переопределение `dump/1` / `dump_kind/2` для plain-kind (`:string`, `:integer`) MUST быть
  идемпотентным: на read-пути оно применяется к значению, уже прошедшему dump профиля
  записи, а нормализовать его нечем. У форматируемых kind эту роль играет `cast` в
  `coerce/2` — там значение возвращается к каноническому виду до dump.

  ## Опции

  Все опции — литералы (`docs/rules/20-agreements.md`, «Опции `use`»): ключи и значения
  проверяются при раскрытии `use`, атрибут или вызов функции в опции — `CompileError`
  «ожидается литерал».
  """

  alias Core.Config
  alias Core.Error
  alias Core.Helper
  alias Core.Prim
  alias Core.Result

  @uuid_fmts ~w(full hex urn)a
  @datetime_fmts ~w(datetime iso8601)a
  @date_fmts ~w(date iso8601)a
  @decimal_fmts ~w(decimal string)a

  @allowed_fmts %{
    uuid: @uuid_fmts,
    datetime: @datetime_fmts,
    date: @date_fmts,
    decimal: @decimal_fmts
  }

  @default_fmts %{date: :date}

  @formattable_kinds Enum.sort(Map.keys(@allowed_fmts))
  @plain_kinds ~w(integer string)a
  @coercible_kinds @formattable_kinds ++ @plain_kinds

  @callback dump(struct()) :: term()
  @callback dump_kind(struct(), atom()) :: term()
  @callback load(module(), term()) :: Result.t()
  @callback load_kind(module(), term(), atom()) :: Result.t()
  @callback load!(module(), term()) :: term()

  @optional_callbacks dump_kind: 2, load_kind: 3

  @label "Codec"
  @required_keys ~w(uuid datetime datetime_tz decimal)a
  @optional_keys ~w(date)a
  @expression_keys ~w()a

  # ===== билдер =====

  @doc "Объявить Prim-профиль кодека (`uuid` / `datetime` / `datetime_tz` / `decimal`)."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, @expression_keys, @label)
    validate_profile_opts!(opts)

    quote do
      @behaviour Core.Codec

      @codec_uuid unquote(Keyword.fetch!(opts, :uuid))
      @codec_datetime unquote(Keyword.fetch!(opts, :datetime))
      @codec_datetime_tz unquote(Keyword.fetch!(opts, :datetime_tz))
      @codec_date unquote(fetch_fmt(opts, :date))
      @codec_decimal unquote(Keyword.fetch!(opts, :decimal))

      @doc "Dump Prim по kind (builtin-форматы профиля)."
      @impl true
      def dump_kind(prim, :uuid), do: Core.Codec.dump_uuid(Core.Codec.value(prim), @codec_uuid)

      def dump_kind(prim, :datetime) do
        Core.Codec.dump_datetime(Core.Codec.value(prim), @codec_datetime, @codec_datetime_tz)
      end

      def dump_kind(prim, :date), do: Core.Codec.dump_date(Core.Codec.value(prim), @codec_date)

      def dump_kind(prim, :decimal) do
        Core.Codec.dump_decimal(Core.Codec.value(prim), @codec_decimal)
      end

      def dump_kind(prim, kind) when kind in ~w(integer string)a do
        Core.Codec.value(prim)
      end

      def dump_kind(prim, :composite) do
        dump(Core.Codec.value(prim))
      end

      def dump_kind(prim, kind) do
        Core.Codec.unsupported_kind!(__MODULE__, prim, kind)
      end

      @doc "Load Prim по kind (builtin или composite)."
      @impl true
      def load_kind(mod, raw, :composite) do
        Core.Codec.load_composite(mod, raw, __MODULE__)
      end

      def load_kind(mod, raw, kind) do
        Core.Codec.load_builtin(mod, raw, kind)
      end

      defoverridable dump_kind: 2, load_kind: 3

      @before_compile Core.Codec
    end
  end

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      @doc "Dump Prim: `dump_kind` по `__domain_kind__/0`."
      @impl true
      def dump(%mod{} = prim) do
        dump_kind(prim, mod.__domain_kind__())
      end

      @doc "Load Prim: `load_kind` по `__domain_kind__/0`."
      @impl true
      def load(mod, raw) when is_atom(mod) do
        load_kind(mod, raw, mod.__domain_kind__())
      end

      @doc "Load Prim; при ошибке — raise."
      @impl true
      def load!(mod, raw) when is_atom(mod) do
        Core.Result.unwrap!(load(mod, raw))
      end
    end
  end

  # ---

  defp validate_profile_opts!(opts) do
    Enum.each(@allowed_fmts, fn {key, allowed} ->
      value = fetch_fmt(opts, key)

      if value not in allowed do
        Helper.Opts.reject!("#{@label}: #{key}", "ожидается одно из #{inspect(allowed)}, получено #{inspect(value)}")
      end
    end)

    validate_datetime_tz!(Keyword.fetch!(opts, :datetime_tz))
  end

  defp fetch_fmt(opts, key) when is_map_key(@default_fmts, key) do
    Keyword.get(opts, key, Map.fetch!(@default_fmts, key))
  end

  defp fetch_fmt(opts, key), do: Keyword.fetch!(opts, key)

  defp validate_datetime_tz!(:keep), do: :ok
  defp validate_datetime_tz!(:app), do: :ok

  defp validate_datetime_tz!(tz) when is_binary(tz) do
    if not valid_tz?(tz),
      do: Helper.Opts.reject!("#{@label}: datetime_tz", "неизвестная зона #{inspect(tz)}")

    :ok
  end

  defp validate_datetime_tz!(other) do
    Helper.Opts.reject!(
      "#{@label}: datetime_tz",
      "ожидается :keep, :app или строка IANA-зоны, получено #{inspect(other)}"
    )
  end

  # tz-база не поднимается на этапе компиляции (`ensure_all_started(:tzdata)` тянул бы
  # чтение/скачивание базы внутрь компилятора): если она уже доступна — зона проверяется
  # полностью, иначе только форма имени, а неизвестная зона всплывёт на первом dump.
  defp valid_tz?(tz) do
    case DateTime.shift_zone(DateTime.utc_now(), tz) do
      {:ok, _} -> true
      {:error, :time_zone_not_found} -> false
      {:error, _no_tz_database} -> Regex.match?(~r{^[A-Za-z][A-Za-z0-9+\-_]*(/[A-Za-z0-9+\-_]+)*$}, tz)
    end
  end

  # ===== dump =====

  @doc "Достать value из Prim-struct."
  @spec value(%{__struct__: module(), value: term()}) :: term()

  def value(%_{value: value}), do: value

  @doc false
  @spec dump_uuid(String.t(), atom()) :: String.t()

  def dump_uuid(uuid, fmt) when is_binary(uuid), do: Prim.UUID.format(uuid, fmt)

  @doc false
  @spec dump_datetime(DateTime.t(), atom(), :keep | :app | String.t()) ::
          DateTime.t() | String.t()

  def dump_datetime(%DateTime{} = dt, fmt, tz) do
    dt
    |> shift_tz(tz)
    |> to_datetime_fmt(fmt)
  end

  @doc false
  @spec dump_date(Date.t(), atom()) :: Date.t() | String.t()

  def dump_date(%Date{} = value, :date), do: value
  def dump_date(%Date{} = value, :iso8601), do: Date.to_iso8601(value)

  @doc false
  @spec dump_decimal(Decimal.t(), atom()) :: Decimal.t() | String.t()

  def dump_decimal(%Decimal{} = value, :decimal), do: value
  def dump_decimal(%Decimal{} = value, :string), do: Decimal.to_string(value)

  @doc """
  Ошибка dump для kind, который профиль не обслуживает.

  Кастомный `kind` (не из `Prim.native_kinds/0`) допустим, но профиль обязан объявить
  для него `dump/1` или `dump_kind/2` — иначе неясно, в какой wire-формат его писать.
  """
  @spec unsupported_kind!(module(), struct(), atom()) :: no_return()

  def unsupported_kind!(profile, prim, kind) do
    raise ArgumentError,
          "#{inspect(profile)}: нет правила dump для kind #{inspect(kind)} " <>
            "(#{inspect(prim.__struct__)}); объявите dump/1 или dump_kind/2 в профиле"
  end

  # ---

  defp shift_tz(%DateTime{} = dt, :keep), do: dt
  defp shift_tz(%DateTime{} = dt, :app), do: DateTime.shift_zone!(dt, Config.tz())
  defp shift_tz(%DateTime{} = dt, tz) when is_binary(tz), do: DateTime.shift_zone!(dt, tz)

  defp to_datetime_fmt(%DateTime{} = dt, :datetime), do: dt
  defp to_datetime_fmt(%DateTime{} = dt, :iso8601), do: DateTime.to_iso8601(dt)

  # ===== load =====

  @doc """
  Builtin load: `mod.new/1` (cast Prim принимает допустимые wire-формы).

  Кастомный `kind` обслуживается тем же `mod.new/1`: load формат-агностичен, приведение
  делает сам примитив. Профиль может переопределить `load_kind/3`.
  """
  @spec load_builtin(module(), term(), atom()) :: Result.t()

  def load_builtin(mod, raw, _kind) when is_atom(mod) do
    mod.new(raw)
  end

  @doc """
  Load композита: `load(base, raw)` → `mod.new(inner)`.

  Ошибку базы отдаёт вместо ошибки композита, поэтому её `detail` по всей цепочке редактирует
  флаг композита (`sensitive:` или `personal:`), а не базы: иначе композит над обычной базой
  отдал бы сырое значение.
  """
  @spec load_composite(module(), term(), module()) :: Result.t()

  def load_composite(mod, raw, codec) when is_atom(mod) and is_atom(codec) do
    case codec.load(mod.__domain_base__(), raw) do
      {:ok, inner} -> mod.new(inner)
      {:error, %Error{} = error} -> {:error, Prim.redact_for(mod, error)}
    end
  end

  # ===== coerce =====

  @doc """
  Kinds, значение которых `coerce/2` приводит к Prim: форматируемые профилем и plain.

  Единственный источник этого списка: `Core.View` типизирует по нему поля `prim:`,
  `Core.Codec.Redump` — проверяет спеку формы.
  """
  @spec coercible_kinds() :: [atom()]

  def coercible_kinds, do: @coercible_kinds

  @doc """
  Значения `mod` приводимы к Prim (`coerce/2`): kind leaf-примитива — из
  `coercible_kinds/0`.

  Цепочка `Prim.Compose` резолвится до leaf: wire-формат композита задаёт его база.
  Kind самого композита при этом может быть кастомным — правило dump для него объявляет
  профиль, ровно как на агрегатном пути.
  """
  @spec coercible?(module()) :: boolean()

  def coercible?(mod) when is_atom(mod) do
    case Prim.chain(mod) do
      [] -> false
      chain -> leaf_kind(List.last(chain)) in @coercible_kinds
    end
  end

  @doc """
  Prim `mod` годен для read-пути (`Core.View`, `Core.Codec.Redump`): `mod` — Prim, он не объявлен
  sensitive — чувствительному значению не место в read-модели, и его значение приводится из wire
  (`coercible?/1`). Sensitive решает раньше приводимости: такой Prim закрыт при любом kind.

  Не бросает: отказ на языке декларации (`CompileError` опции макроса, `ArgumentError` функции
  над данными) строит вызывающий.
  """
  @spec check_readable(module()) :: Result.unit(:not_prim | :not_coercible | :sensitive)

  def check_readable(mod) when is_atom(mod) do
    cond do
      not Prim.prim?(mod) -> {:error, :not_prim}
      mod.__domain_sensitive__() -> {:error, :sensitive}
      not coercible?(mod) -> {:error, :not_coercible}
      true -> :ok
    end
  end

  @doc """
  Значение без Prim-обёртки → Prim `mod`, годный для `dump/1`.

  Read-путь не валидирует: значение уже прошло запись, и `new/1` поднял бы доменную
  ошибку там, где обработать её нечем. Поэтому применяются только `cast` и `mutate`
  leaf-примитива (его `__domain_type_opts__/0` — tz и precision), а `validate` — нет,
  и struct собирается напрямую. Единственное место, где Prim строится в обход `new/1`.

  Значение plain-kind (`:string`, `:integer`) оборачивается как есть: приводить его
  не к чему, но обёртка нужна — иначе переопределение `dump/1` в профиле осталось бы
  только на агрегатном пути, и wire-формы разошлись бы.

  Цепочка `Prim.Compose` восстанавливается целиком (`%Mod{value: %Base{}}`), поэтому
  `dump/1` видит тот же композит, что и на агрегатном пути.

  `:error` — если `mod` не Prim, значение неприводимо или kind leaf-примитива не из
  `coercible_kinds/0` (кастомный kind: правило dump для него объявляет профиль, а из
  raw-значения собрать его Prim здесь нечем).
  """
  @spec coerce(module(), term()) :: {:ok, struct()} | :error

  def coerce(_mod, nil), do: :error

  def coerce(mod, value) when is_atom(mod) do
    case Prim.chain(mod) do
      [] -> :error
      chain -> coerce_chain(chain, value)
    end
  end

  # ---

  defp leaf_kind(leaf), do: leaf.__domain_kind__()

  defp coerce_chain(chain, value) do
    leaf = List.last(chain)

    case normalize_raw(leaf_kind(leaf), value, leaf.__domain_type_opts__()) do
      {:ok, normalized} -> {:ok, wrap_chain(chain, normalized)}
      :error -> :error
    end
  end

  defp wrap_chain([mod], value), do: struct!(mod, value: value)

  defp wrap_chain(chain, value) do
    chain
    |> Enum.reverse()
    |> Enum.reduce(value, &struct!(&1, value: &2))
  end

  defp normalize_raw(:datetime, value, type_opts) do
    with {:ok, datetime} <- Prim.DateTime.cast(value),
         {:ok, shifted} <- Prim.DateTime.mutate(datetime, type_opts),
         do: {:ok, shifted},
         else: ({:error, _} -> :error)
  end

  defp normalize_raw(:date, value, _type_opts), do: normalized(Prim.Date.cast(value))
  defp normalize_raw(:uuid, value, _type_opts), do: normalized(Prim.UUID.cast(value))
  defp normalize_raw(:decimal, value, _type_opts), do: normalized(Prim.Decimal.cast(value))
  defp normalize_raw(kind, value, _type_opts) when kind in @plain_kinds, do: {:ok, value}
  defp normalize_raw(_kind, _value, _type_opts), do: :error

  defp normalized({:ok, value}), do: {:ok, value}
  defp normalized({:error, _}), do: :error
end
