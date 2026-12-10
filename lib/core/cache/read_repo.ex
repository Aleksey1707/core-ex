defmodule Core.Cache.ReadRepo do
  @moduledoc """
  Билдер кеширующего фасада read-репозитория: `use Core.Cache.ReadRepo, behaviour: <ReadRepo>`.

  Фасад реализует тот же behaviour, что и read-репозиторий, поэтому подмена реализации
  в `Core.Config.repo!/1` (`config :project, <ReadRepo>, <ReadRepo>.Cached`) не меняет
  usecases. Через кеш идёт только `get/4` при `version == :current`; `%Version{}`, прочие
  методы и вызов с опциями, которые могут менять данные (например, `prefix:`), делегируются
  в store.

  ## Конфигурация

  Конфиг кеша — app-env потребителя под модулем фасада:

      config :project, <ReadRepo>.Cached,
        store: <ReadRepo>.Pg,
        ttl_ms: 300_000

  `store:` — модуль read-репозитория, `ttl_ms:` — положительное целое без дефолта. Читает
  `Core.Config.cache!/1` в рантайме, на каждом вызове фасада: подмена store и TTL не требует
  пересборки. Значение кладётся в кеш с `expire: ttl_ms`.

  ## Опции вызова

  В кеш попадают только вызовы, чьи ключи `opts` — из списка, который не меняет данные:
  `:store`, `:timeout`, `:log`, `:telemetry_options`. `:store` подменяет store на один вызов
  (тестовый дублёр) и вырезается до делегирования. Любой другой ключ — вызов идёт в store мимо
  кеша.

  ## Исходы и исключения

  Исход обращения эмитится в `Core.Cache.Telemetry`: `:hit`, `:miss`, `:store_error`,
  `:cache_error`. `{:error, _}` store не кешируется, `not_found` — тоже: вызывающий получает ту
  же ошибку. Исключение, `throw` и `exit` store ловятся внутри fallback и поднимаются снаружи
  тем же видом и стектрейсом, store читается один раз.

  Недоступный кеш (`{:error, _}` Cachex, `exit` вызова Courier или библиотека собрана без
  Cachex) — исход `:cache_error` и прямое чтение store: вспомогательный процесс не кладёт путь
  чтения.

  Cachex выполняет fallback в процессе своего Courier, поэтому фасад захватывает контекст OTel
  и метаданные Logger вызывающего и восстанавливает их внутри fallback. Ожидание в Courier —
  `GenServer.call` с `:infinity`: его ограничивает только таймаут самого store, а не таймаут
  вызова Cachex.

  ## Что экспортирует

  Кроме колбэков `behaviour:` — `cache/0` (атом процесса Cachex, `<Фасад>.Cache`),
  `cache_name/0` (метка телеметрии, `inspect(cache())`). Инвалидация в этом билдере не
  объявляется: её добавляет отдельный инвалидатор.

  ## Опции

  Все опции — литералы (`docs/rules/20-agreements.md`, «Опции `use`»): атрибут или вызов
  функции в опции — `CompileError` «ожидается литерал».

  - `behaviour:` — read-репозиторий (`use Core.Repo`). Обязан объявлять `get/4`; behaviour
    состояния на версии (`get_at`, `get_many_at`) не кешируется и даёт `CompileError`.
  """

  alias Core.Helper

  @label "Cache.ReadRepo"
  @required_keys ~w(behaviour)a
  @optional_keys []
  @expression_keys []
  @versioned ~w(get_at get_many_at)a

  @doc "Объявить кеширующий фасад read-репозитория."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, @expression_keys, @label)
    behaviour = Helper.Opts.module!(opts, :behaviour, @label)
    callbacks = callbacks!(behaviour)

    quote do
      @behaviour unquote(behaviour)

      @doc "Имя процесса Cachex фасада."
      @spec cache() :: atom()

      def cache, do: Core.Cache.ReadRepo.cache(__MODULE__)

      @doc "Метка кеша для telemetry и логов."
      @spec cache_name() :: String.t()

      def cache_name, do: inspect(cache())

      unquote(callback_defs(behaviour, callbacks))
    end
  end

  @doc "Имя процесса Cachex фасада: `<Фасад>.Cache`."
  @spec cache(module()) :: atom()

  # Имя процесса Cachex — атом из модуля фасада и фиксированного суффикса; `safe_concat` не
  # годится: атома может ещё не быть, пока дерево не подняло Cachex.
  # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
  def cache(facade) when is_atom(facade), do: Module.concat(facade, Cache)

  # ---

  defp callbacks!(behaviour) do
    unless Helper.Module.exports?(behaviour, :behaviour_info, 1) do
      Helper.Opts.reject!(
        "#{@label}: behaviour",
        "модуль #{inspect(behaviour)} не объявляет @callback (нужен use Core.Repo)"
      )
    end

    callbacks = behaviour.behaviour_info(:callbacks)

    cond do
      not Enum.any?(callbacks, &match?({:get, 4}, &1)) ->
        Helper.Opts.reject!(
          "#{@label}: behaviour",
          "модуль #{inspect(behaviour)} должен объявлять get/4"
        )

      Enum.any?(callbacks, fn {name, _arity} -> name in @versioned end) ->
        Helper.Opts.reject!(
          "#{@label}: behaviour",
          "модуль #{inspect(behaviour)} — состояние на версии (get_at): такой read-репозиторий не кешируется"
        )

      true ->
        callbacks
    end
  end

  defp callback_defs(behaviour, callbacks) do
    defs =
      callbacks
      |> Enum.uniq_by(fn {name, _arity} -> name end)
      |> Enum.map(fn {name, _arity} ->
        callbacks
        |> Enum.filter(fn {callback, _arity} -> callback == name end)
        |> Enum.map(fn {_name, callback_arity} -> callback_arity end)
        |> Enum.max()
        |> callback_def(name, behaviour)
      end)

    quote do
      (unquote_splicing(defs))
    end
  end

  defp callback_def(4, :get, behaviour) do
    args = Macro.generate_arguments(3, behaviour)
    opts = Macro.var(:opts, behaviour)

    quote do
      @doc "Прочитать сущность: `:current` — через кеш, версия — из store."
      @spec get(term(), Core.Version.expected(), Core.Context.t(), keyword()) :: Core.Result.t()

      def get(unquote_splicing(args), unquote(opts) \\ []) when is_list(unquote(opts)) do
        Core.Cache.ReadRepo.Runtime.get(
          __MODULE__,
          unquote_splicing(args),
          unquote(opts)
        )
      end
    end
  end

  defp callback_def(4, :get!, behaviour) do
    args = Macro.generate_arguments(3, behaviour)
    opts = Macro.var(:opts, behaviour)

    quote do
      @doc "Прочитать сущность; при ошибке — raise, как `get!/4` store."
      @spec get!(term(), Core.Version.expected(), Core.Context.t(), keyword()) :: term()

      def get!(unquote_splicing(args), unquote(opts) \\ []) when is_list(unquote(opts)) do
        Core.Result.unwrap!(get(unquote_splicing(args), unquote(opts)))
      end
    end
  end

  defp callback_def(arity, name, behaviour) do
    args = Macro.generate_arguments(arity - 1, behaviour)
    opts = Macro.var(:opts, behaviour)

    quote do
      @doc false
      def unquote(name)(unquote_splicing(args), unquote(opts) \\ []) when is_list(unquote(opts)) do
        Core.Cache.ReadRepo.Runtime.call(
          __MODULE__,
          unquote(name),
          [unquote_splicing(args)],
          unquote(opts)
        )
      end
    end
  end
end
