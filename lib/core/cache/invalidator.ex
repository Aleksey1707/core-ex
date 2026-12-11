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
      `policy: :id` обязательна; при `policy: :all` — `CompileError`;
    - `events:` — `:all` (по умолчанию у топика-модуля: теги кодека семейства и ключи
      `__es_upcasts__/0`) или `{Кодек, :функция}` с подмножеством wire-тегов; у строкового
      топика обязательна. Список строк тегов запрещён, тег вне кодека — `CompileError`;
    - `await:` — модуль проекции, необязательная. Допустима только у топика-модуля с
      `policy: :id` и `id: :aggregate`, и агрегат топика должен быть среди агрегатов `await`
      проекции, иначе `CompileError`.
  - `on_invalid_id:` — политика битого `aggr_id`: `:invalidate_all` (по умолчанию) или `:skip`.
  - `await_timeout_ms:` — предел ожидания проекции, положительное целое, по умолчанию 5 000 мс.
    Значение — компромисс между свежестью и задержкой подписчика: пачка проекции после commit
    обычно укладывается в миллисекунды, а 5 с покрывают отставшую на несколько пачек ноду, не
    задерживая очередь инвалидаций надолго при зависшей проекции. Отсчёт идёт на каждое
    сообщение с `await:`, поэтому при массовом изменении одного id предел действует на каждое
    событие.

  ## Поведение

  `on_message/3` по тегу заголовка `name` находит топик:

  - чужой тег — `{:skip, :irrelevant_event}` без метрики и лога;
  - `policy: :all` — `invalidate_all/0`;
  - `policy: :id` — id разбирается по `id:`. Неудача — `warning`, событие `:broken_id` и по
    `on_invalid_id:` полный сброс либо `{:skip, :invalid_aggregate_id}`;
  - при `await:` — `Projection.await(Агрегат, id, await_timeout_ms:)` до `invalidate/1`; любой
    отказ ожидания — `{:error, %Error{}}` с ошибкой ожидания в cause, инвалидации и события
    `[:cache, :invalidation]` нет, подписчик повторит сообщение;
  - затем `invalidate/1`; её отказ — `invalidate_all/0`, отказ и того — `{:error, %Error{}}`
    (подписчик повторит сообщение).

  ## Ожидание проекции

  Read-модель на проекции пишет таблицу из `es_events`, а инвалидатор читает outbox через
  брокер: от одного события идут два независимых асинхронных пути, и порядок между ними не
  гарантирован. Инвалидация, пришедшая раньше commit'а проекции, перечитает старую строку и
  закеширует её на весь TTL. Поэтому у read-модели на проекции топик объявляет `await:`
  проекции, и инвалидация идёт не раньше, чем чекпоинт догонит последнее событие потока.

  Проекция обрабатывает глобальный поток последовательно, поэтому застрявшая проекция
  задерживает все инвалидации: подписчик ждёт её до `await_timeout_ms:`, получает отказ и
  повторяет сообщение. Отставание видно алертом `EsProjectionLagging`, а не только по растущей
  очереди кеша.

  Незапущенный кеш — успех: `invalidate/1` и `invalidate_all/0` фасада возвращают `:ok`, гасить
  нечего. DLQ у инвалидатора нет: выброшенная инвалидация — потерянная, переигрывать её незачем.

  ## Метрики

  Исход инвалидации эмитит только инвалидатор, через `Core.Cache.Telemetry.emit_invalidation/2`:
  событие `[:cache, :invalidation]`, `%{count: 1}`, metadata `%{cache: String.t(), result:
  :invalidated | :cleared | :broken_id}`. Прямой вызов `invalidate/1` из usecase счётчик
  не трогает. Метку `cache` даёт `cache_name/0` фасада — та же строка, что в событиях обращений.

  ## Сгенерированные функции

  `cache/0`, `topics/0`, `from_message/1` и `on_message/3`; все `defoverridable`.
  `topics/0` — список `{топик, opts}` для дерева кеша, в opts — `policy:` и, если объявлена,
  `await:`.
  """

  alias Core.Error
  alias Core.Helper
  alias Core.Mq
  alias Core.Mq.Message

  require Error
  require Logger

  @label "Cache.Invalidator"
  @required_keys ~w(cache topics)a
  @optional_keys ~w(on_invalid_id await_timeout_ms)a
  @topic_keys ~w(policy id events await)a
  @string_topic_keys ~w(id events await)a
  @invalid_id_policies ~w(invalidate_all skip)a
  @policies ~w(id all)a
  @default_await_timeout_ms 5_000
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

    config = %{
      cache: cache,
      on_invalid_id: on_invalid_id,
      topics: topics,
      await_timeout_ms: await_timeout_ms!(opts)
    }

    public = Enum.map(topics, &{&1.topic, topic_opts(&1)})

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
    id = id!(opts, :module, policy, codec)

    %{
      source: source,
      topic: source.topic(),
      policy: policy,
      id: id,
      await: await!(opts, :module, policy, id, codec),
      events: events!(opts, :module, allowed) |> Enum.sort()
    }
  end

  defp topic!({topic, opts}) when is_binary(topic) and is_list(opts) do
    Helper.Opts.validate!(opts, ~w(policy)a, @string_topic_keys, "#{@label}: topics")
    topic = topic_name!(topic)
    policy = policy!(opts)
    id = id!(opts, :string, policy, nil)
    await = await!(opts, :string, id, nil)
    events = events!(opts, :string, nil)
    %{source: topic, topic: topic, policy: policy, id: id, await: await, events: Enum.sort(events)}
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
      {:ok, _id} when policy == :all -> reject_topic(:id, "только у топика с policy: :id")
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

  # await допустим только у топика-модуля с Prim ID агрегата: разобранный id — закрытый struct,
  # который принимает сгенерированный `await/3` проекции, а агрегат топика должен быть среди её
  # потоков.
  defp await!(opts, :string, _id, _codec) do
    case Keyword.fetch(opts, :await) do
      :error -> nil
      {:ok, _projection} -> reject_topic(:await, "только у топика-модуля с id: :aggregate")
    end
  end

  defp await!(opts, :module, policy, id, codec) do
    case Keyword.fetch(opts, :await) do
      :error -> nil
      {:ok, projection} -> await_projection!(projection, policy, id, codec)
    end
  end

  defp await_projection!(projection, policy, id, codec) do
    projection =
      Helper.Opts.module!([await: projection], :await, "#{@label}: topics", exports: [__es_projection__: 0])

    aggregate = codec.__codec_union__().__es_aggregate__()
    aggregate_id = codec.__es_aggregate_id__()
    awaited = projected_aggregates(projection.__es_projection__().streams)

    cond do
      policy != :id ->
        reject_topic(:await, "только у топика с policy: :id (политика :all гасит кеш целиком)")

      not match?({:aggregate, _}, id) ->
        reject_topic(
          :await,
          "только у топика с policy: :id и id: :aggregate (политика :all гасит кеш целиком)"
        )

      {aggregate, aggregate_id} not in awaited ->
        reject_topic(
          :await,
          "агрегат #{inspect(aggregate)} не среди агрегатов проекции #{inspect(projection)}: " <>
            inspect(Enum.map(awaited, &elem(&1, 0)))
        )

      true ->
        %{projection: projection, aggregate: aggregate}
    end
  end

  defp projected_aggregates(streams) do
    for {_type, %{codec: codec}} <- streams,
        do: {codec.__codec_union__().__es_aggregate__(), codec.__es_aggregate_id__()}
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

  defp await_timeout_ms!(opts) do
    value = Keyword.get(opts, :await_timeout_ms, @default_await_timeout_ms)

    if is_integer(value) and value > 0,
      do: value,
      else: reject(:await_timeout_ms, "ожидается положительное целое, получено #{inspect(value)}")
  end

  defp topic_opts(%{policy: policy, await: nil}), do: [policy: policy]

  defp topic_opts(%{policy: policy, await: %{projection: projection}}),
    do: [policy: policy, await: projection]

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
      topic -> invalidate_topic(topic, message, config)
    end
  end

  # ---

  defp invalidate_topic(%{policy: :all}, _message, %{cache: cache}), do: clear(cache)

  defp invalidate_topic(%{policy: :id} = topic, message, config) do
    case parse_id(topic.id, message) do
      {:ok, id} ->
        await_and_invalidate(topic, id, config)

      :error ->
        broken_id(config.cache, config.on_invalid_id)
    end
  end

  # Ожидание — до invalidate/1: иначе промах после инвалидации перечитал бы старую строку и
  # закешировал её на весь TTL.
  defp await_and_invalidate(%{await: nil}, id, %{cache: cache}), do: invalidate_id(cache, id)

  defp await_and_invalidate(%{await: %{projection: projection, aggregate: aggregate}}, id, config) do
    case projection.await(aggregate, id, config.await_timeout_ms) do
      :ok -> invalidate_id(config.cache, id)
      {:error, %Error{} = error} -> await_failed(error)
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
    with :ok <- cache.invalidate_all(),
         do: success(cache, :cleared)
  end

  defp await_failed(%Error{} = error) do
    {:error,
     Error.app(
       code: :await_failed,
       ns: :cache,
       message: "Проекция не дождалась записи — инвалидация отложена",
       parent: error
     )}
  end

  defp broken_id(cache, on_invalid_id) do
    name = cache.cache_name()
    Logger.warning("cache: invalidation cache=#{name} result=broken_id")
    Core.Cache.Telemetry.emit_invalidation(name, :broken_id)

    case on_invalid_id do
      :invalidate_all ->
        with :ok <- cache.invalidate_all(),
             do: :ok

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
