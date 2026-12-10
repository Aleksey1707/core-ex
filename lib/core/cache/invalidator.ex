defmodule Core.Cache.Invalidator do
  @moduledoc """
  Билдер инвалидатора кеша по топикам outbox: `use Core.Cache.Invalidator, cache: <Cached>, topics: [...]`.

  Записи outbox, доставленные подписчиком, гасят кеш по заголовкам `name` и `aggr_id`; тело
  сообщения не разбирается. Набор событий топика по умолчанию выводится из кодека семейства
  (`types/0` плюс старые теги `__es_upcasts__/0`), чужой тег пропускается без метрики и лога.

      defmodule Project.Domain.Orders.Order.Invalidator do
        use Core.Cache.Invalidator,
          cache: Project.Domain.Orders.Order.ReadRepo.Cached,
          topics: [
            {Project.Domain.Orders.Order.Outbox, policy: :id},
            {"orders.audit", policy: :all, events: {Project.Domain.Orders.Order.Event.Codec, :audit_tags}}
          ]
      end

  ## Опции

  Все опции — литералы (`docs/rules/20-agreements.md`, «Опции `use`»): атрибут или вызов
  функции в опции — `CompileError` «ожидается литерал».

  - `cache:` — модуль фасада (`use Core.Cache.ReadRepo`): `invalidate/1`, `invalidate_all/0`,
    `cache/0` и `cache_name/0`.
  - `topics:` — список элементов `{Модуль outbox | "строка", opts}`. Опции элемента:
    - `policy:` — `:id` (гасить id из заголовка) или `:all` (полный сброс); обязательна;
    - `id:` — `:aggregate` (по умолчанию у топика-модуля: Prim ID агрегата из кодека семейства,
      `new/1` от заголовка `aggr_id`), `:string` (значение заголовка как есть) или
      `{Модуль, :функция}` с результатом `{:ok, id} | :error`; у строкового топика при
      `policy: :id` обязательна;
    - `events:` — `:all` (по умолчанию у топика-модуля: теги кодека семейства и ключи
      `__es_upcasts__/0`) или `{Кодек, :функция}` с подмножеством wire-тегов; у строкового
      топика обязательна. Список строк тегов запрещён, тег вне кодека — `CompileError`.
  - `on_invalid_id:` — политика битого `aggr_id`: `:invalidate_all` (по умолчанию) или `:skip`.

  ## Поведение

  `on_message/3` по тегу заголовка `name` находит топик:

  - чужой тег — `{:skip, :irrelevant_event}` без метрики и лога;
  - `policy: :all` — `invalidate_all/0`;
  - `policy: :id` — id разбирается по `id:`. Неудача — `warning`, событие `:broken_id` и по
    `on_invalid_id:` полный сброс либо `{:skip, :invalid_aggregate_id}`;
  - затем `invalidate/1`; её отказ — `invalidate_all/0`, отказ и того — `{:error, %Error{}}`
    (подписчик повторит сообщение).

  Незапущенный кеш — успех: `invalidate/1` и `invalidate_all/0` фасада возвращают `:ok`, гасить
  нечего. DLQ у инвалидатора нет: выброшенная инвалидация — потерянная, переигрывать её незачем.

  ## Метрики

  Исход инвалидации эмитит только инвалидатор, через `Core.Cache.Telemetry.emit_invalidation/2`:
  событие `[:cache, :invalidation]`, `%{count: 1}`, metadata `%{cache: String.t(), result:
  :invalidated | :cleared | :broken_id}`. Прямой вызов `invalidate/1` из usecase счётчик
  не трогает. Метку `cache` даёт `cache_name/0` фасада — та же строка, что в событиях обращений.

  ## Сгенерированные функции

  `cache/0`, `topics/0`, `from_message/1` и `on_message/3`; все `defoverridable`.
  `topics/0` — список `{топик, opts}` для дерева кеша, в opts — `policy:`.
  """

  alias Core.Helper
  alias Core.Mq
  alias Core.Mq.Message

  require Logger

  @label "Cache.Invalidator"
  @required_keys ~w(cache topics)a
  @optional_keys ~w(on_invalid_id)a
  @topic_keys ~w(policy id events)a
  @invalid_id_policies ~w(invalidate_all skip)a
  @policies ~w(id all)a
  @name_header "name"
  @aggr_id_header "aggr_id"

  # ===== билдер =====

  @doc "Объявить инвалидатор кеша по топикам outbox."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, [], @label)

    cache =
      Helper.Opts.module!(
        opts,
        :cache,
        @label,
        exports: [cache: 0, cache_name: 0, invalidate: 1, invalidate_all: 0]
      )

    on_invalid_id = on_invalid_id!(opts)
    topics = topics!(opts)
    config = %{cache: cache, on_invalid_id: on_invalid_id, topics: topics}
    public = Enum.map(topics, &{&1.topic, [policy: &1.policy]})

    quote do
      @doc "Фасад кеша, которым гасит инвалидатор."
      @spec cache() :: module()

      def cache, do: unquote(cache)

      @doc "Топики и их опции для дерева кеша."
      @spec topics() :: [{String.t(), keyword()}]

      def topics, do: unquote(Macro.escape(public))

      @doc "Разобрать сообщение подписчика: тело не читается, возвращается само сообщение."
      @spec from_message(Core.Mq.Message.t()) :: {:ok, Core.Mq.Message.t()}

      def from_message(%Core.Mq.Message{} = message), do: {:ok, message}

      @doc "Гасить кеш по заголовкам записи outbox."
      @spec on_message(Core.Mq.Message.t(), term(), Core.Context.t()) :: Core.PubSub.handler_result()

      def on_message(message, _data, _context) do
        Core.Cache.Invalidator.handle(message, unquote(Macro.escape(config)))
      end

      defoverridable cache: 0, topics: 0, from_message: 1, on_message: 3
    end
  end

  # ---

  defp topic!({source, opts}) when is_atom(source) and is_list(opts) do
    Helper.Opts.validate!(opts, ~w(policy)a, @topic_keys, "#{@label}: topics")
    source = outbox!(source)
    codec = source.__es_event__().__es_codec__()
    allowed = codec_events(codec)
    policy = policy!(opts)

    %{
      source: source,
      topic: source.topic(),
      policy: policy,
      id: id!(opts, :module, policy, codec),
      events: events!(opts, :module, allowed) |> Enum.sort()
    }
  end

  defp topic!({topic, opts}) when is_binary(topic) and is_list(opts) do
    Helper.Opts.validate!(opts, ~w(policy)a, ~w(id events)a, "#{@label}: topics")
    topic = topic_name!(topic)
    policy = policy!(opts)
    id = id!(opts, :string, policy, nil)
    events = events!(opts, :string, nil)
    %{source: topic, topic: topic, policy: policy, id: id, events: Enum.sort(events)}
  end

  defp topic!(other) do
    Helper.Opts.reject!(
      "#{@label}: topics",
      "ожидается {Модуль outbox | строка, opts}, получено #{inspect(other)}"
    )
  end

  defp topic_name!(topic) do
    case Core.Outbox.Topic.new(topic) do
      {:ok, topic} -> Core.Outbox.Topic.value(topic)
      {:error, error} -> Helper.Opts.reject!("#{@label}: topics", "недопустимый топик: #{error.message}")
    end
  end

  defp outbox!(module) do
    Helper.Opts.module!([source: module], :source, "#{@label}: topics", exports: [topic: 0, __es_event__: 0])
  end

  defp policy!(opts) do
    policy = Keyword.fetch!(opts, :policy)

    if policy in @policies,
      do: policy,
      else: reject_topic(:policy, "ожидается :id или :all, получено #{inspect(policy)}")
  end

  # id нужен только политике :id; у топика-модуля дефолт — Prim ID агрегата кодека семейства.
  defp id!(opts, kind, policy, codec) do
    case Keyword.fetch(opts, :id) do
      :error -> default_id(policy, kind, codec)
      {:ok, id} -> id_value!(id, kind, codec)
    end
  end

  defp default_id(:id, :module, codec), do: {:aggregate, codec.__es_aggregate_id__()}

  defp default_id(:id, :string, _codec),
    do: reject_topic(:id, "у строкового топика с policy: :id обязательна")

  defp default_id(:all, _kind, _codec), do: nil

  defp id_value!(:aggregate, :module, codec), do: {:aggregate, codec.__es_aggregate_id__()}
  defp id_value!(:aggregate, :string, _codec), do: reject_topic(:id, ":aggregate — только у топика-модуля")
  defp id_value!(:string, _kind, _codec), do: :string

  defp id_value!({module, fun}, _kind, _codec) when is_atom(module) and is_atom(fun),
    do: id_function!(module, fun)

  defp id_value!(other, _kind, _codec),
    do: reject_topic(:id, "ожидается :aggregate, :string или {Модуль, :функция}, получено #{inspect(other)}")

  defp id_function!(module, fun) when is_atom(module) and is_atom(fun) do
    _module = Helper.Opts.module!([module: module], :module, "#{@label}: topics: id", exports: [{fun, 1}])
    {:function, module, fun}
  end

  # events у топика-модуля по умолчанию — все теги кодеков семейства; у строкового топика
  # источник тегов только явный {Кодек, :функция}.
  defp events!(opts, kind, allowed) do
    case Keyword.fetch(opts, :events) do
      :error -> default_events(kind, allowed)
      {:ok, :all} -> all_events(kind, allowed)
      {:ok, {module, fun}} -> subset_events!(module, fun, allowed)
      {:ok, other} -> reject_topic(:events, events_shape(other))
    end
  end

  defp default_events(:module, allowed), do: allowed
  defp default_events(:string, _allowed), do: reject_topic(:events, "у строкового топика обязательна")

  defp all_events(:module, allowed), do: allowed

  defp all_events(:string, _allowed),
    do: reject_topic(:events, "у строкового топика обязательна: :all — только у топика-модуля")

  defp subset_events!(module, fun, allowed) do
    _module = Helper.Opts.module!([module: module], :module, "#{@label}: topics: events", exports: [{fun, 0}])

    tags =
      case apply(module, fun, []) do
        tags when is_list(tags) ->
          tags

        %MapSet{} = tags ->
          MapSet.to_list(tags)

        other ->
          reject_topic(
            :events,
            "функция #{inspect(module)}.#{fun}/0 вернула #{inspect(other)}, ожидается список тегов"
          )
      end

    if Enum.all?(tags, &is_binary/1),
      do: :ok,
      else: reject_topic(:events, "ожидается список строковых тегов, получено #{inspect(tags)}")

    allowed = allowed || codec_events(module)
    foreign = Enum.reject(tags, &(&1 in allowed))

    if foreign == [],
      do: tags,
      else: reject_topic(:events, "теги вне кодека: #{inspect(foreign)}")
  end

  defp events_shape(tags) when is_list(tags) do
    "строки тегов запрещены, ожидается :all или {Кодек, :функция}, получено #{inspect(tags)}"
  end

  defp events_shape(other), do: "ожидается :all или {Кодек, :функция}, получено #{inspect(other)}"

  defp codec_events(codec), do: MapSet.union(codec.types(), MapSet.new(Map.keys(codec.__es_upcasts__())))

  @spec reject(String.t(), String.t()) :: no_return()

  defp reject(key, message), do: Helper.Opts.reject!("#{@label}: #{key}", message)

  @spec reject_topic(String.t(), String.t()) :: no_return()

  defp reject_topic(key, message), do: Helper.Opts.reject!("#{@label}: topics: #{key}", message)

  defp on_invalid_id!(opts) do
    value = Keyword.get(opts, :on_invalid_id, :invalidate_all)

    if value in @invalid_id_policies,
      do: value,
      else: reject(:on_invalid_id, "ожидается :invalidate_all или :skip, получено #{inspect(value)}")
  end

  defp topics!(opts) do
    case Keyword.fetch!(opts, :topics) do
      topics when is_list(topics) -> Enum.map(topics, &topic!/1)
      other -> reject(:topics, "ожидается список, получено #{inspect(other)}")
    end
  end

  # ===== обработка =====

  @doc false
  @spec handle(Message.t(), map()) :: Core.PubSub.handler_result()

  def handle(%Message{} = message, %{topics: topics} = config) do
    tag = Mq.Message.find_header(message, Mq.HeaderKey.new!(@name_header))

    case Enum.find(topics, &(tag in &1.events)) do
      nil -> {:skip, :irrelevant_event}
      topic -> invalidate(topic, message, config)
    end
  end

  # ---

  defp invalidate(%{policy: :all}, _message, %{cache: cache}), do: clear(cache)

  defp invalidate(%{policy: :id} = topic, message, %{cache: cache, on_invalid_id: on_invalid_id}) do
    case parse_id(topic.id, message) do
      {:ok, id} ->
        invalidate_id(cache, id)

      :error ->
        broken_id(cache, on_invalid_id)
    end
  end

  defp invalidate_id(cache, id) do
    case cache.invalidate(id) do
      :ok ->
        success(cache, :invalidated)

      {:error, %Core.Error{}} ->
        clear(cache)
    end
  end

  defp clear(cache) do
    case perform_clear(cache) do
      :ok -> success(cache, :cleared)
      {:error, %Core.Error{}} = error -> error
    end
  end

  defp perform_clear(cache) do
    case cache.invalidate_all() do
      :ok -> :ok
      {:error, %Core.Error{}} = error -> error
    end
  end

  defp broken_id(cache, on_invalid_id) do
    name = cache.cache_name()
    Logger.warning("cache: invalidation cache=#{name} result=broken_id")
    Core.Cache.Telemetry.emit_invalidation(name, :broken_id)

    case on_invalid_id do
      :invalidate_all ->
        case perform_clear(cache) do
          :ok -> :ok
          {:error, %Core.Error{}} = error -> error
        end

      :skip ->
        {:skip, :invalid_aggregate_id}
    end
  end

  defp success(cache, result) do
    name = cache.cache_name()
    Logger.debug("cache: invalidation cache=#{name} result=#{result}")
    Core.Cache.Telemetry.emit_invalidation(name, result)
    :ok
  end

  defp parse_id({:aggregate, prim}, message) do
    case header(message, @aggr_id_header) do
      nil -> :error
      raw -> aggregate_id(prim, raw)
    end
  end

  defp parse_id(:string, message) do
    case header(message, @aggr_id_header) do
      nil -> :error
      raw -> {:ok, raw}
    end
  end

  defp parse_id({:function, module, fun}, message) do
    case header(message, @aggr_id_header) do
      nil ->
        :error

      raw ->
        case apply(module, fun, [raw]) do
          {:ok, id} -> {:ok, id}
          _other -> :error
        end
    end
  end

  defp parse_id(nil, _message), do: :error

  defp aggregate_id(prim, raw) do
    case prim.new(raw) do
      {:ok, id} -> {:ok, id}
      {:error, _reason} -> :error
    end
  end

  defp header(message, name), do: Mq.Message.find_header(message, Mq.HeaderKey.new!(name))
end
