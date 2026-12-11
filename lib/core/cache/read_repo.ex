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

  ## Поколения и инвалидация

  Маркеры поколений лежат в том же Cachex: `{:epoch, Фасад}` и `{:gen, Фасад, id}`, значение
  маркера — `make_ref()`. В кеше лежит `{epoch, gen, value}`, где `value` — результат store.
  Маркер создаётся `get` и, если его нет, `put` свежего токена: `put_new` в Cachex 4.1.1 нет, а
  `get_and_update` включил бы транзакционный режим.

  На промахе fallback читает или создаёт epoch, затем gen, затем store; успех —
  `{:commit, {epoch, gen, value}, expire: ttl_ms}`. Маркерам продлевается TTL до `2 × ttl_ms`,
  чтобы маркер не истёк раньше значения. На попадании и после промаха ответ сверяется с
  текущими маркерами. Несовпадение или отсутствие маркера — удаление ключа и один повторный
  `fetch`; второе несовпадение — прямое чтение store без записи в кеш, исход `:miss`. Поэтому
  чтение, начатое до инвалидации, не оставляет устаревшего значения до TTL.

  `invalidate/1` удаляет gen, затем ключ без скоупа: все ACL-скоупы id становятся недоступны,
  хотя их значения физически доживают до TTL. `invalidate_all/0` удаляет epoch, затем делает
  `clear`; ошибка `clear` игнорируется, корректность держит epoch. Оба возвращают
  `Core.Result.unit()`: незапущенный кеш — `:ok` (гасить нечего), прочий отказ или `exit` —
  `{:error, %Error{kind: :app, ns: :cache}}` с причиной в цепочке.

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
  `cache_name/0` (метка телеметрии, `inspect(cache())`), `invalidate/1` и `invalidate_all/0`.

  ## Опции

  Все опции — литералы (`docs/rules/20-agreements.md`, «Опции `use`»): атрибут или вызов
  функции в опции — `CompileError` «ожидается литерал».

  - `behaviour:` — read-репозиторий (`use Core.Repo`). Обязан объявлять `get/4`; behaviour
    состояния на версии (`get_at`, `get_many_at`) не кешируется и даёт `CompileError`.
  - `scope:` — необязательная `{Модуль, :функция}`: вызывается с `(context, opts)` без
    `:store`, результат входит в ключ `{Фасад, id, scope}`. Так ACL-скоуп не даёт отдать
    запись одного пользователя другому; `invalidate/1` гасит все скоупы id.
  """

  alias Core.Helper

  @label "Cache.ReadRepo"
  @required_keys ~w(behaviour)a
  @optional_keys ~w(scope)a
  @expression_keys []
  @versioned ~w(get_at get_many_at)a

  @doc "Объявить кеширующий фасад read-репозитория."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, @expression_keys, @label)
    behaviour = Helper.Opts.module!(opts, :behaviour, @label)
    callbacks = callbacks!(behaviour)
    scope = scope!(opts)

    quote do
      @behaviour unquote(behaviour)

      @doc "Имя процесса Cachex фасада."
      @spec cache() :: atom()

      def cache, do: Core.Cache.ReadRepo.cache(__MODULE__)

      @doc "Метка кеша для telemetry и логов."
      @spec cache_name() :: String.t()

      def cache_name, do: inspect(cache())

      @doc """
      Сбросить кеш идентификатора: все ACL-скоупы становятся недоступны.

      Значения скоупов физически доживают до TTL.
      """
      @spec invalidate(term()) :: Core.Result.unit()

      def invalidate(id), do: Core.Cache.ReadRepo.Runtime.invalidate(__MODULE__, id)

      @doc "Сбросить кеш целиком."
      @spec invalidate_all() :: Core.Result.unit()

      def invalidate_all, do: Core.Cache.ReadRepo.Runtime.invalidate_all(__MODULE__)

      unquote(callback_defs(behaviour, callbacks, scope))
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

  defp scope!(opts) do
    case Keyword.fetch(opts, :scope) do
      :error ->
        nil

      {:ok, {module, fun}} when is_atom(module) and is_atom(fun) ->
        {module, fun}

      {:ok, value} ->
        Helper.Opts.reject!("Cache.ReadRepo: scope", "ожидается {Модуль, :функция}, получено #{inspect(value)}")
    end
  end

  defp callback_defs(behaviour, callbacks, scope) do
    defs =
      callbacks
      |> Enum.uniq_by(fn {name, _arity} -> name end)
      |> Enum.map(fn {name, _arity} ->
        callbacks
        |> Enum.filter(fn {callback, _arity} -> callback == name end)
        |> Enum.map(fn {_name, callback_arity} -> callback_arity end)
        |> Enum.max()
        |> callback_def(name, behaviour, scope)
      end)

    quote do
      (unquote_splicing(defs))
    end
  end

  defp callback_def(4, :get, behaviour, scope) do
    args = Macro.generate_arguments(3, behaviour)
    opts = Macro.var(:opts, behaviour)

    quote do
      @doc "Прочитать сущность: `:current` — через кеш, версия — из store."
      @spec get(term(), Core.Version.expected(), Core.Context.t(), keyword()) :: Core.Result.t()

      def get(unquote_splicing(args), unquote(opts) \\ []) when is_list(unquote(opts)) do
        Core.Cache.ReadRepo.Runtime.get(
          __MODULE__,
          unquote_splicing(args),
          unquote(opts),
          unquote(Macro.escape(scope))
        )
      end
    end
  end

  defp callback_def(4, :get!, behaviour, _scope) do
    args = Macro.generate_arguments(3, behaviour)
    opts = Macro.var(:opts, behaviour)

    quote generated: true do
      @doc "Прочитать сущность; при ошибке — raise, как `get!/4` store."
      @spec get!(term(), Core.Version.expected(), Core.Context.t(), keyword()) :: struct()

      def get!(unquote_splicing(args), unquote(opts) \\ []) when is_list(unquote(opts)) do
        case get(unquote_splicing(args), unquote(opts)) do
          {:ok, value} -> value
          {:error, %Core.Error{} = error} -> raise Core.Exc, error
        end
      end
    end
  end

  defp callback_def(arity, name, behaviour, _scope) do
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
