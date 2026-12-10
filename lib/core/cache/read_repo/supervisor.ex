defmodule Core.Cache.ReadRepo.Supervisor do
  @stream_reader Core.Mq.Stream.Reader

  @reader_owned ~w(name topic subscriber_name initial_offset)a

  @subscriber_owned ~w(name topic reader_module reader subscribe from_message on_message dlq_writer dlq_handle dlq_topic max_attempts)a

  @tree_opts_schema [
    cache: [
      type: {:custom, Core.Options.Type, :module, []},
      type_doc: "`t:module/0`",
      required: true,
      doc: "Модуль кеширующего фасада (`use Core.Cache.ReadRepo`): его `cache/0` — имя Cachex."
    ],
    enabled: [type: :boolean, required: true, doc: "Корневой тумблер: `false` — дерево не стартует."],
    name: Core.Helper.StartOpts.name_option("Имя дерева; из него строятся имена читателей и подписчиков."),
    invalidator: [
      type: :keyword_list,
      required: true,
      keys: [
        module: [
          type: {:custom, Core.Options.Type, :module, []},
          type_doc: "`t:module/0`",
          required: true,
          doc: "Модуль инвалидатора (`use Core.Cache.Invalidator`)."
        ],
        enabled: [
          type: :boolean,
          required: true,
          doc: "Подчинённый тумблер: `false` — кеш без подписчиков инвалидации."
        ],
        subscriber_name: [
          type: :string,
          required: true,
          doc: "База курсора; итоговый курсор — `\"<subscriber_name>.<instance>\"`."
        ],
        instance: [
          type: :any,
          doc: "Экземпляр для курсора; по умолчанию `node()` при распределённом Erlang."
        ],
        reader: [
          type: :keyword_list,
          default: [],
          doc: "Опции `Core.Mq.Stream.Reader` без `name:`, `topic:`, `subscriber_name:`, `initial_offset:`."
        ],
        subscriber: [
          type: :keyword_list,
          default: [],
          doc: "Опции `Core.PubSub.MqSubscriberReliable` без имени, топика, читателя, подписки и DLQ."
        ]
      ],
      doc: "Инвалидатор кеша: модуль, его тумблер и опции подписчика."
    ]
  ]

  @moduledoc """
  Дерево кеша read-модели: Cachex фасада и подписчики инвалидатора на RabbitMQ Stream.

      {Core.Cache.ReadRepo.Supervisor,
       enabled: true,
       cache: Project.Domain.Orders.Order.ReadRepo.Cached,
       name: Project.Domain.Orders.Order.Cache,
       invalidator: [
         module: Project.Domain.Orders.Order.Invalidator,
         enabled: true,
         subscriber_name: "order-cache",
         instance: System.get_env("POD_NAME"),
         reader: [connection: Project.Mq.Connection],
         subscriber: [poll_interval_ms: 100]
       ]}

  Приложение ставит в `children/0` каталога read-модели один корень — это дерево. Оно
  поднимает Cachex под именем `cache/0` фасада, затем `Core.PubSub.MqSubscriberReliable.Supervisor`
  с подписчиком инвалидатора на каждый топик `Invalidator.topics/0`.

  `rest_for_one`: падение Cachex перезапускает подписчиков, падение подписчика — его читателя и
  топики после него. Читатель каждого топика — всегда `Core.Mq.Stream.Reader`: выбора модуля нет,
  поэтому инвалидатор на Kafka невозможен по построению. Курсор — `"<subscriber_name>.<instance>"`,
  `instance:` по умолчанию — `node()`; без распределённого Erlang она обязательна. Символы вне
  `^[a-zA-Z0-9._-]+$` в `instance:` заменяются на `_`.

  ## Тумблеры

  `enabled:` — корень: `false` — дерево не стартует (`:ignore`, `info`). `invalidator.enabled:` —
  подчинённый тумблер: кеш остаётся и работает на одном TTL, подписчиков и читателей нет.

  ## Опции

  Неизвестная опция, отсутствие обязательной и значение не той формы — `ArgumentError` при любом
  `enabled:`. При `enabled: true` дополнительно проверяются клиент Cachex, конфигурация фасада
  (`Core.Config.cache!/1`), реализация behaviour фасада store и топики инвалидатора; при
  включённом инвалидаторе — клиент RabbitMQ Stream и идентичность экземпляра.

  #{Core.Options.docs(@tree_opts_schema)}
  """

  use Supervisor
  use Core.Options

  alias Core.Cache
  alias Core.Config
  alias Core.Helper
  alias Core.Mq
  alias Core.PubSub.MqSubscriberReliable

  require Logger

  @typedoc "Проверенный топик инвалидатора: имя, Prim топика и имена процессов читателя и подписчика."
  @type topic :: %{topic: String.t(), prim: Mq.Topic.t(), reader: atom(), subscriber: atom()}

  @typedoc "Проверенные опции инвалидатора."
  @type invalidator :: %{
          module: module(),
          enabled: boolean(),
          subscriber_name: String.t(),
          instance: term(),
          reader: keyword(),
          subscriber: keyword()
        }

  @typedoc "Проверенные опции дерева."
  @type options :: %{
          enabled: boolean(),
          cache: module(),
          name: atom(),
          invalidator: invalidator(),
          topics: [topic()],
          cursor: Mq.SubscriberName.t() | nil
        }

  @typedoc "Элемент `watch:` плагина `Core.Workers.PromEx` и `stream_readers:` плагина `Core.Mq.PromEx`."
  @type watch_item :: %{component: String.t(), name: atom()}

  # ===== старт =====

  @doc "Спецификация ребёнка супервизора: `id` — `name:` дерева, без него — модуль фасада."
  @spec child_spec(keyword()) :: Supervisor.child_spec()

  def child_spec(opts) when is_list(opts) do
    %{
      id: Keyword.get(opts, :name) || Keyword.get(opts, :cache, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  @opts_schema @tree_opts_schema
  @doc """
  Запустить дерево кеша; `:ignore` — корень отключён.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec start_link(keyword()) :: Supervisor.on_start()

  def start_link(opts) when is_list(opts) do
    opts
    |> options!(label(:start_link))
    |> ensure_available!()
    |> start()
  end

  @opts_schema @tree_opts_schema
  @doc """
  Элементы `watch:` плагина `Core.Workers.PromEx`: Cachex фасада и элементы дерева подписчиков.

  При `enabled: false` элементов нет; при выключенном инвалидаторе остаётся Cachex.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec watch_list(keyword()) :: [watch_item()]

  def watch_list(opts) when is_list(opts) do
    case options!(opts, label(:watch_list)) do
      %{enabled: false} ->
        []

      %{cache: cache, invalidator: %{enabled: false}} ->
        [cache_item(cache)]

      options ->
        [cache_item(options.cache) | MqSubscriberReliable.Supervisor.watch_list(subscriber_opts(options))]
    end
  end

  @opts_schema @tree_opts_schema
  @doc """
  Элементы `stream_readers:` плагина `Core.Mq.PromEx` — читатели топиков инвалидатора.

  При `enabled: false` или выключенном инвалидаторе элементов нет.

  ## Опции

  #{Core.Options.docs(@opts_schema)}
  """
  @spec stream_readers(keyword()) :: [watch_item()]

  def stream_readers(opts) when is_list(opts) do
    case options!(opts, label(:stream_readers)) do
      %{enabled: false} -> []
      %{invalidator: %{enabled: false}} -> []
      options -> MqSubscriberReliable.Supervisor.stream_readers(subscriber_opts(options))
    end
  end

  # ---

  defp options!(opts, label) do
    cache = Keyword.fetch!(opts, :cache)
    enabled = Keyword.fetch!(opts, :enabled)
    name = tree_name!(Keyword.get(opts, :name), cache, label)
    invalidator = invalidator_opts!(Keyword.fetch!(opts, :invalidator), label)

    options = %{enabled: enabled, cache: cache, name: name, invalidator: invalidator, topics: [], cursor: nil}

    if enabled,
      do: resolve!(options, label),
      else: options
  end

  defp tree_name!(nil, cache, _label), do: cache
  defp tree_name!(name, _cache, _label) when is_atom(name), do: name

  defp tree_name!(name, _cache, label) do
    raise ArgumentError,
          "#{label}: опция :name — ожидается атом: из него строятся имена процессов, " <>
            "получено #{inspect(name)}"
  end

  defp invalidator_opts!(invalidator, label) do
    module = Keyword.fetch!(invalidator, :module)
    enabled = Keyword.fetch!(invalidator, :enabled)
    subscriber_name = subscriber_name!(Keyword.fetch!(invalidator, :subscriber_name), label)

    %{
      module: module,
      enabled: enabled,
      subscriber_name: subscriber_name,
      instance: Keyword.get(invalidator, :instance),
      reader: reader_opts!(Keyword.get(invalidator, :reader, []), label),
      subscriber: subscriber_opts!(Keyword.get(invalidator, :subscriber, []), label)
    }
  end

  defp subscriber_name!(value, label) do
    case Mq.SubscriberName.new(value) do
      {:ok, _prim} ->
        value

      {:error, error} ->
        raise ArgumentError,
              "#{label}: опция :invalidator: subscriber_name — " <> Core.Error.format_chain(error)
    end
  end

  defp reader_opts!(opts, label) do
    case Enum.find(@reader_owned, &Keyword.has_key?(opts, &1)) do
      nil ->
        opts

      key ->
        raise ArgumentError,
              "#{label}: опция :invalidator: reader — ожидаются опции читателя без :#{key}, " <>
                "его задаёт дерево, получено #{inspect(opts)}"
    end
  end

  defp subscriber_opts!(opts, label) do
    case Enum.find(@subscriber_owned, &Keyword.has_key?(opts, &1)) do
      nil ->
        opts

      key ->
        raise ArgumentError,
              "#{label}: опция :invalidator: subscriber — ожидаются опции подписчика без :#{key}, " <>
                "его задаёт дерево или DLQ у инвалидатора нет, получено #{inspect(opts)}"
    end
  end

  defp resolve!(options, label) do
    invalidator = options.invalidator
    module = invalidator.module

    exports!(module, "опция :invalidator: module", label, cache: 0, topics: 0)

    if invalidator.enabled,
      do: exports!(module, "опция :invalidator: module", label, from_message: 1, on_message: 3)

    unless module.cache() == options.cache do
      raise ArgumentError,
            "#{label}: опция :invalidator: module — cache() инвалидатора #{inspect(module.cache())} " <>
              "не совпадает с фасадом #{inspect(options.cache)}"
    end

    topics = topics!(module, options, label)

    cursor =
      if invalidator.enabled,
        do: cursor!(invalidator, label),
        else: nil

    %{options | topics: topics, cursor: cursor}
  end

  defp exports!(module, what, label, exports) do
    missing = for {fun, arity} <- exports, not Helper.Module.exports?(module, fun, arity), do: "#{fun}/#{arity}"

    if missing != [] do
      raise ArgumentError,
            "#{label}: #{what} — #{inspect(module)} не объявляет " <>
              "#{Enum.join(missing, ", ")} (нужен use Core.Cache.Invalidator)"
    end

    :ok
  end

  defp topics!(module, options, label) do
    topics = module.topics()

    unless is_list(topics) and topics != [] do
      raise ArgumentError,
            "#{label}: опция :invalidator: module — топики инвалидатора пусты: " <>
              "#{inspect(module)}.topics/0 вернул #{inspect(topics)}"
    end

    parsed = Enum.map(topics, &topic!(&1, options, label))

    Core.Options.unique!(
      label,
      :topics,
      "топики без повторов: по топику строятся имена процессов",
      Enum.map(parsed, & &1.topic)
    )

    parsed
  end

  defp topic!({topic, _opts}, options, label) when is_binary(topic) and topic != "" do
    prim =
      case Mq.Topic.new(topic) do
        {:ok, prim} ->
          prim

        {:error, error} ->
          raise ArgumentError,
                "#{label}: опция :invalidator: module — недопустимый топик #{inspect(topic)}: " <>
                  Core.Error.format_chain(error)
      end

    # Имена процессов строятся из опций дерева — доверенного конфига, а не внешних данных.
    # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
    reader = Module.concat([options.name, Reader, topic])
    # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
    subscriber = Module.concat([options.name, Subscriber, topic])

    %{topic: topic, prim: prim, reader: reader, subscriber: subscriber}
  end

  defp topic!(other, _options, label) do
    raise ArgumentError,
          "#{label}: опция :invalidator: module — ожидается топик {строка, opts}, " <>
            "получено #{inspect(other)}"
  end

  defp cursor!(invalidator, label) do
    instance = instance!(invalidator.instance, label)
    value = "#{invalidator.subscriber_name}.#{sanitize(instance)}"

    case Mq.SubscriberName.new(value) do
      {:ok, prim} ->
        prim

      {:error, error} ->
        raise ArgumentError,
              "#{label}: опция :invalidator: instance — курсор #{inspect(value)} вне " <>
                "Core.Mq.SubscriberName: " <> Core.Error.format_chain(error)
    end
  end

  defp instance!(nil, label) do
    if Node.alive?() do
      sanitize(Atom.to_string(node()))
    else
      raise ArgumentError,
            "#{label}: опция :invalidator: instance — обязательна без распределённого Erlang: " <>
              "все ноды — nonode@nohost"
    end
  end

  defp instance!(value, _label) when is_binary(value), do: value
  defp instance!(value, _label) when is_atom(value), do: Atom.to_string(value)

  defp instance!(value, label) do
    raise ArgumentError,
          "#{label}: опция :invalidator: instance — ожидается строка или атом, " <>
            "получено #{inspect(value)}"
  end

  defp sanitize(value), do: String.replace(value, ~r/[^a-zA-Z0-9._-]/, "_")

  defp ensure_available!(%{enabled: false} = options), do: options

  defp ensure_available!(%{cache: cache} = options) do
    Cache.ensure_available!()
    config = Config.cache!(cache)
    store = Keyword.fetch!(config, :store)
    check_store!(cache, store)

    if options.invalidator.enabled,
      do: Mq.Stream.ensure_available!()

    options
  end

  defp check_store!(facade, store) do
    callbacks =
      facade.__info__(:attributes)
      |> Keyword.get_values(:behaviour)
      |> List.flatten()
      |> Enum.flat_map(& &1.behaviour_info(:callbacks))
      |> Enum.uniq()

    if callbacks == [] do
      raise ArgumentError,
            "#{label(:start_link)}: опция :cache — #{inspect(facade)} не объявляет @behaviour " <>
              "(нужен use Core.Cache.ReadRepo)"
    end

    missing =
      for {fun, arity} <- callbacks,
          not Helper.Module.exports?(store, fun, arity),
          do: "#{fun}/#{arity}"

    if missing != [] do
      raise ArgumentError,
            "#{label(:start_link)}: опция :cache — store #{inspect(store)} не реализует behaviour " <>
              "#{inspect(facade)}: нет #{Enum.join(missing, ", ")}"
    end

    :ok
  end

  defp start(%{enabled: false, cache: cache}) do
    Logger.info("дерево кеша: отключено: cache=#{inspect(cache)}")
    :ignore
  end

  defp start(%{cache: cache, invalidator: invalidator, topics: topics} = options) do
    unless invalidator.enabled,
      do: Logger.info("дерево кеша: инвалидатор отключён: cache=#{inspect(cache)}")

    with {:ok, _pid} = started <- Supervisor.start_link(__MODULE__, options, name: options.name) do
      Logger.info("дерево кеша: запущен: cache=#{inspect(cache)} topics=#{Enum.map_join(topics, ",", & &1.topic)}")

      started
    end
  end

  defp cache_item(cache), do: %{component: "cache:#{inspect(cache)}", name: cache.cache()}

  defp label(fun), do: "#{inspect(__MODULE__)}.#{fun}/1"

  # ===== дети =====

  @doc false
  @impl true
  @spec init(options()) :: {:ok, {Supervisor.sup_flags(), [Supervisor.child_spec()]}}

  def init(options) do
    children = [cache_child(options.cache) | subscriber_children(options)]

    Supervisor.init(children, strategy: :rest_for_one)
  end

  # ---

  defp cache_child(facade) do
    cache = facade.cache()
    %{id: cache, start: {Cachex, :start_link, [cache]}}
  end

  defp subscriber_children(%{invalidator: %{enabled: false}}), do: []

  defp subscriber_children(options),
    do: [{MqSubscriberReliable.Supervisor, subscriber_opts(options)}]

  # ===== общее =====

  defp subscriber_opts(options) do
    invalidator = options.invalidator

    [
      enabled: invalidator.enabled,
      component: inspect(options.cache),
      # Имя дерева подписчиков — из опций дерева, доверенного конфига.
      # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
      name: Module.concat(options.name, Subscriber),
      topics:
        Enum.map(options.topics, fn topic ->
          [
            reader: {@stream_reader, reader_opts(topic, options.cursor, invalidator.reader)},
            subscriber: subscriber_topic_opts(topic, invalidator)
          ]
        end)
    ]
  end

  defp reader_opts(topic, cursor, reader) do
    [
      name: topic.reader,
      topic: topic.prim,
      subscriber_name: cursor,
      initial_offset: {:stored, :next}
    ] ++ reader
  end

  defp subscriber_topic_opts(topic, invalidator) do
    [
      name: topic.subscriber,
      topic: topic.topic,
      from_message: Function.capture(invalidator.module, :from_message, 1),
      on_message: Function.capture(invalidator.module, :on_message, 3)
    ] ++ invalidator.subscriber
  end
end
