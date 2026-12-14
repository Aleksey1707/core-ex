defmodule Core.View do
  @moduledoc """
  Билдер read-модели: структура представления и её dump-only кодек из одной декларации.

  ```elixir
  use Core.View,
    fields: [
      id: [prim: Agg.ID],
      status: [enum: Agg.Status],
      version: [type: :pos_integer],
      created_at: [prim: Agg.CreatedAt],
      closed_at: [prim: Agg.ClosedAt, optional: true]
    ]
  ```

  Поле объявляется тем **Prim**, которым оно живёт в домене, — из него берутся и тип
  (`String.t()`, `DateTime.t()`, `Decimal.t()`), и wire-формат: значение приводится к
  своему Prim и дампится обычным `codec.dump/1` (`Core.Codec.Helper.dump_raw/3`). Поэтому
  read-путь не может разойтись с агрегатным, а поле, добавленное в структуру, не может
  остаться недампленным: и то и другое порождает одна и та же строка декларации.

  Значения во View — примитивные (`13-repos.md`): Prim в спеке задаёт формат, но в
  структуру не попадает. Sensitive Prim отвергается — чувствительному значению не место
  в read-модели.

  ## Виды полей

  | Ключ | Значение | Дамп |
  |---|---|---|
  | `prim:` | Prim-модуль | `Codec.Helper.dump_raw/3` (в формате профиля кодека) |
  | `enum:` | модуль `Core.Enum` | атом как есть |
  | `type:` | `:string` / `:boolean` / `:integer` / `:pos_integer` / `:non_neg_integer` / `:map` | как есть |
  | `view:` | вложенный View | его кодеком через фасад |
  | `form:` | имя формы из `forms:` | дампером формы (`dump_form/3`) |
  | `list:` | вложенная спека | поэлементно |
  | `set:` | вложенная спека элемента | поэлементно, список по JSON-кодировке wire элемента |
  | `map:` | `[key: спека, value: спека]` | объект: ключ и значение — каждый по своей спеке |
  | `jsonb:` | модуль типа или `{Модуль, :функция}` спеки `Core.Codec.Redump` | пере-дампом нагрузки |

  `optional: true` выводит поле из `@enforce_keys` и добавляет `| nil` в тип.

  `forms:` объявляет именованные map-формы вложенных значений (`stage`, `item_progress`):
  у них появляется свой `@type`, на который могут ссылаться read-схемы.

  Генерируются `@enforce_keys`, `defstruct`, `@type t`, `@type write_t` (равен `t()`), `new/1`
  (keyword), маркер `__view__/0`, общая декларация полей `__core_fields__/0` (`Core.Field`,
  внутренняя; её читает `Core.Field.introspect/1` — и у собранного модуля, и у собирающегося
  через атрибут `@core_fields`, поэтому подписям хватает `labels:`) и вложенный `Codec` —
  dump-only плагин фасада (`loadable: false`), который регистрируется в `Codec.plugins()`
  наравне с остальными.

  `personal:` и `subject:` у View нет — ПДн-место задают структура по полям и нагрузка события, а
  уничтоженное значение в представление не попадает: его преобразует проекция. Поэтому тип записи
  `write_t()` равен типу чтения `t()`: поле `entity: View` в спеке полей ссылается на него. Ключи —
  `CompileError`.

  `jsonb: Type` ссылается на спеку типа плагина (`{:codec, Type}`): её выводит плагин по декларации
  типа и реестру вариантов или объявляет колбэк `redump_spec/1`, разрешает фасад при исполнении. Prim, `Core.Enum` и
  не собранный модуль — `CompileError`; есть ли у типа спека, сборка не проверяет. `jsonb: {Мод, :fun}` —
  для форм без типа: словаря, варианта, который выбирает родитель, тега вне jsonb.

  `type: :map` — jsonb без форматируемых Prim (`:uuid` / `:datetime` / `:date` / `:decimal`) на любой
  глубине: словарь строк, свободная map. Переводить в ней нечего, поэтому она уходит как есть, без
  спеки пере-дампа; форма с такими Prim — `jsonb:`.

  `set:` и `map:` — поле-множество и поле-словарь спеки полей (ADR-0091). Struct держит `MapSet` и map
  с ключами своего вида (`MapSet.t(элемент)`, `%{optional(ключ) => значение}`), а наружу уходит та же
  форма, что wire плагина по полям: множество — список по JSON-кодировке wire элемента, без повторов;
  словарь — объект, ключ enum — строкой. Ключ — вид с wire-строкой (Prim со строковой базой, `enum:`,
  `type: :string`), не ПДн. jsonb-колонка отдаёт множество списком, ключ и элемент enum, дату и
  `Decimal` — строкой: `new/1` приводит такое значение к форме типа (список — в `MapSet`, строку enum
  — в атом через `cast/1`, значение Prim — через `Core.Codec.coerce/2`; неприводимое остаётся как
  есть), литерал `%View{}` в `to_view/1` собирает `MapSet` и значения вида сам. Дамп тотален: и не приведённая jsonb-форма уходит тем же wire.
  `type: :map` — значение без спеки ключа и значения, `map:` — словарь со спекой.

  `jsonb:` типизируется `map()`; jsonb-массив объявляется `list: [jsonb: Type]` (или
  `list: [jsonb: {Мод, :спека}]`) — тогда и тип (`[map()]`), и пере-дамп идут поэлементно.

  Собирать представление в `to_view/1` SHOULD литералом `%View{...}` — неизвестный ключ там
  ловит компилятор. `new/1` — для динамической сборки: он отвергает ключ, которого нет в
  декларации (`KeyError`), иначе опечатка в имени необязательного поля ушла бы в API как `nil`.
  """

  alias Core.Helper
  alias Core.View.Dumper
  alias Core.View.Field
  alias Core.View.Opts

  @label "View"
  @required_keys ~w(fields)a
  @optional_keys ~w(forms)a
  @expression_keys [fields: ~w(typespec)a]

  @doc "Объявить представление read-пути (`fields:` + опционально `forms:`)."
  defmacro __using__(opts) do
    view = __CALLER__.module
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, @expression_keys, @label)

    forms = Opts.forms!(Keyword.get(opts, :forms, []))
    views = Opts.fields!(Keyword.fetch!(opts, :fields), Keyword.keys(forms))
    fields = core_fields(views)
    check_forms_used!(views, forms)

    quote do
      unquote(marker_ast())
      unquote(struct_ast(views))
      unquote(forms_types_ast(forms))
      unquote(type_t_ast(views))
      unquote(new_ast(views))
      unquote(Dumper.codec_ast(view, views, forms))
      unquote(core_fields_ast(fields))
    end
  end

  @doc false
  @spec check_keys!(module(), keyword(), [atom()]) :: :ok

  def check_keys!(view, opts, declared) do
    case Enum.uniq(Keyword.keys(opts)) -- declared do
      [] ->
        :ok

      [key | _] = unknown ->
        raise KeyError,
          key: key,
          term: view,
          message: "#{inspect(view)}: поля #{inspect(unknown)} не объявлены в представлении"
    end
  end

  # jsonb-колонка отдаёт множество списком, ключ и элемент enum — строкой, дату и `Decimal` —
  # строкой: `new/1` приводит поле `set:` / `map:` к форме его типа (`Core.Codec.coerce/2` у Prim).
  # Неприводимое значение остаётся как есть — read-путь не валидирует.
  @doc false
  @spec shape(Opts.spec(), term()) :: term()

  def shape({:set, inner}, items) when is_list(items) or is_struct(items, MapSet),
    do: MapSet.new(items, &shape(inner, &1))

  def shape({:map, key, inner}, map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {k, v} -> {shape(key, k), shape(inner, v)} end)

  def shape({:list, inner}, items) when is_list(items), do: Enum.map(items, &shape(inner, &1))

  def shape({:prim, _mod, _kind}, nil), do: nil

  def shape({:prim, mod, _kind}, value) do
    case Core.Codec.coerce(mod, value) do
      {:ok, prim} -> Core.Prim.unwrap(prim)
      :error -> value
    end
  end

  def shape({:enum, mod}, value) when is_binary(value) do
    case mod.cast(value) do
      {:ok, value} -> value
      {:error, _reason} -> value
    end
  end

  def shape(_spec, value), do: value

  # ---

  # `__core_fields__/0` — проекция IR View на общий IR: вид Prim без своего kind, метаданные
  # read-пути постоянны (wire — имя поля, `default`/`subject`/`personal` отсутствуют).
  defp core_fields(views) do
    Enum.map(views, fn %Field{name: name, spec: spec, optional?: optional?} ->
      %Core.Field{
        name: name,
        wire: Atom.to_string(name),
        spec: core_spec(spec),
        optional?: optional?,
        default: :none,
        subject: nil,
        personal: nil
      }
    end)
  end

  defp core_spec({:prim, mod, _kind}), do: {:prim, mod}
  defp core_spec({kind, inner}) when kind in ~w(list set)a, do: {kind, core_spec(inner)}
  defp core_spec({:map, key, value}), do: {:map, core_spec(key), core_spec(value)}
  defp core_spec(spec), do: spec

  defp check_forms_used!(fields, forms) do
    used = reachable_forms(Opts.used_forms(fields), forms)

    case Enum.reject(Keyword.keys(forms), &MapSet.member?(used, &1)) do
      [] ->
        :ok

      unused ->
        Helper.Opts.reject!("#{@label}: forms", "формы #{inspect(unused)} объявлены, но не используются")
    end
  end

  # Достижимость считается от `fields:`, а не объединением всех форм: форма, на которую
  # ссылается только другая мёртвая форма, тоже мертва.
  defp reachable_forms(used, forms) do
    next =
      Enum.reduce(used, used, fn name, acc ->
        MapSet.union(acc, Opts.used_forms(Keyword.fetch!(forms, name)))
      end)

    if MapSet.equal?(next, used),
      do: used,
      else: reachable_forms(next, forms)
  end

  defp marker_ast do
    quote do
      @doc false
      @spec __view__() :: true

      def __view__, do: true
    end
  end

  defp core_fields_ast(fields) do
    quote do
      # Атрибут, а не только функция: подписи (`use Core.Labels.Fields`) читают декларацию через
      # `Core.Field.introspect/1` ещё в теле модуля, пока функция `__core_fields__/0` недоступна.
      # Ставится после вложенного `Codec`: его плагин обязан видеть тип ручным, иначе сгенерирует
      # свои клаузы рядом с дампером представления (`never match`).
      @core_fields unquote(Macro.escape(fields))

      @doc false
      @spec __core_fields__() :: [Core.Field.t()]

      def __core_fields__, do: @core_fields
    end
  end

  defp struct_ast(fields) do
    required = for %Field{name: name, optional?: false} <- fields, do: name
    all = Enum.map(fields, & &1.name)

    quote do
      @enforce_keys unquote(required)
      defstruct unquote(all)
    end
  end

  defp forms_types_ast(forms) do
    for {name, fields} <- forms do
      quote do
        @typedoc "Форма `#{unquote(name)}` представления."
        @type unquote({name, [], nil}) :: unquote(map_type_ast(fields))
      end
    end
  end

  defp type_t_ast(fields) do
    quote do
      @typedoc "Представление read-пути."
      @type t :: %__MODULE__{unquote_splicing(type_pairs(fields))}

      @typedoc "Тип записи представления: равен типу чтения — ПДн-мест у View нет."
      @type write_t :: t()
    end
  end

  defp map_type_ast(fields), do: {:%{}, [], type_pairs(fields)}

  defp type_pairs(fields) do
    Enum.map(fields, fn %Field{name: name, type_ast: type, optional?: optional?} ->
      {name, optional_type_ast(type, optional?)}
    end)
  end

  defp optional_type_ast(type, false), do: type
  defp optional_type_ast(type, true), do: quote(do: unquote(type) | nil)

  defp new_ast(fields) do
    declared = Enum.map(fields, & &1.name)

    quote do
      @doc "Собрать представление из keyword-списка полей."
      @spec new(keyword()) :: t()

      def new(opts) when is_list(opts) do
        Core.View.check_keys!(__MODULE__, opts, unquote(declared))

        %__MODULE__{unquote_splicing(new_pairs(fields))}
      end
    end
  end

  defp new_pairs(fields) do
    Enum.map(fields, fn
      %Field{name: name, optional?: false} = field ->
        {name, shape_ast(field, quote(do: Keyword.fetch!(opts, unquote(name))))}

      %Field{name: name, optional?: true} = field ->
        {name, shape_ast(field, quote(do: Keyword.get(opts, unquote(name))))}
    end)
  end

  defp shape_ast(%Field{shape?: false}, value), do: value
  defp shape_ast(%Field{shape?: true, shape_ast: shape_ast}, value), do: Field.bind_shape(shape_ast, value)
end
