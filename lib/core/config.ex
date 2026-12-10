defmodule Core.Config do
  @moduledoc """
  Контракт настроек, от которых зависит Core.

  Единственная точка, где библиотека знает что-либо о приложении-потребителе.
  Всё лежит под собственным OTP-приложением `:core` — имя хоста нигде не зашито.

  ## Обязательные

  ```elixir
  config :core,
    otp_app: :project,
    dao: Project.Infra.DAO,
    codec: Project.Codec.Internal
  ```

  - `otp_app` — приложение, в app-env которого потребитель держит свои DI-ключи
    «behaviour → реализация». Читается на компиляции call site (`repo!/1`), поэтому
    задаётся в `config.exs`, а не в `runtime.exs`.
  - `dao` — `Ecto.Repo` приложения.
  - `codec` — entity-фасад Codec для внутреннего wire (БД / outbox); Core ходит только
    через него (`dump/1`, `load/2`, `load!/2`).

  ## Опциональные

  ```elixir
  config :core,
    tz: "Etc/UTC",
    telemetry_prefix: [:project]
  ```

  - `tz` — часовой пояс приложения по умолчанию; дефолт `"Etc/UTC"`.
  - `telemetry_prefix` — префикс имён telemetry-событий Core; дефолт `[otp_app()]`.
    Задавайте явно, если имена метрик должны пережить смену `otp_app`.
  - `clock` — реализация доменного времени `Core.Clock`; дефолт `Core.Clock.System`, в тестах —
    `Core.Clock.Test`.

  ## Подсистемы

  ```elixir
  config :core, Core.Security.Secret, secret_key: "<base64 fernet key>"

  config :core, Core.Es.Personal.KeyStore.Pg,
    keks: %{1 => "<base64 32 байт>"},
    current_kek: 1,
    index_secret: "<base64 32 байт>"
  ```

  Хранилище ключей субъектов (`Core.Es.Personal.KeyStore.Pg`) нужно только приложению с ПДн в
  событиях; форму его конфигурации проверяет `Core.Es.Personal.KeyStore.Pg.ensure_configured!/0`.

  ## DI репозиториев

  Реализация резолвится по конвенции `<Behaviour>.Pg` (`repo!/1`, `outbox_repo/0`, `key_store/0`);
  ключ в конфигурации нужен только тому, кто подменяет реализацию. Решение и его
  цена — `docs/adr/0006-repo-impl-resolved-by-convention.md`.
  """

  @app :core
  @default_tz "Etc/UTC"
  # Реализация часов по умолчанию — атомом, а не алиасом: `Core.Clock.System` реализует behaviour
  # `Core.Clock`, а тот ходит сюда за `clock/0`, и ссылка отсюда замкнула бы цикл компиляции.
  @default_clock :"Elixir.Core.Clock.System"

  @doc "OTP-приложение потребителя: где лежат его DI-ключи «behaviour → реализация»."
  @spec otp_app() :: atom()

  def otp_app, do: fetch!(:otp_app)

  @doc "Ecto-репозиторий приложения."
  @spec dao() :: module()

  def dao, do: fetch!(:dao)

  @doc false
  @spec dao(module() | nil) :: module()

  def dao(nil), do: dao()
  def dao(dao) when is_atom(dao), do: dao

  @doc "Entity-фасад Codec для внутреннего wire (БД / outbox)."
  @spec codec() :: module()

  def codec, do: fetch!(:codec)

  @doc false
  @spec codec(module() | nil) :: module()

  def codec(nil), do: codec()
  def codec(codec) when is_atom(codec), do: codec

  @doc """
  Реализация репозитория для доменного behaviour: из app-env потребителя, иначе `<Behaviour>.Pg`.

      @repo Config.repo!(Project.Domain.Users.User.Repo)

  Разворачивается в `Application.compile_env/3` по ключу `behaviour` в приложении `otp_app/0`:
  значение запекается на компиляции call site, а правка ключа заставляет его перекомпилировать.
  Ключ нужен только нестандартной реализации:

      config :project, Project.Domain.Users.User.Repo, Project.Domain....User.Repo.Memory

  Модуль-реализация проверяется на компиляции — и выведенный по конвенции, и заданный ключом.
  """
  @spec repo!(Macro.t()) :: Macro.t()

  defmacro repo!(behaviour) do
    app = otp_app()
    module = Macro.expand_literals(behaviour, __CALLER__)

    quote do
      Core.Config.ensure_repo!(
        Application.compile_env(unquote(app), unquote(module), unquote(default_repo(module))),
        unquote(module),
        unquote(app)
      )
    end
  end

  @doc false
  @spec ensure_repo!(module(), module(), atom()) :: module()

  def ensure_repo!(impl, behaviour, app) do
    case Code.ensure_compiled(impl) do
      {:module, module} ->
        module

      {:error, reason} ->
        raise CompileError,
          description:
            "Core.Config.repo!(#{inspect(behaviour)}): реализация #{inspect(impl)} недоступна " <>
              "(#{inspect(reason)}); задайте `config #{inspect(app)}, #{inspect(behaviour)}, <Impl>`"
    end
  end

  @doc """
  Конфигурация кеша read-модели: app-env потребителя под модулем фасада `<ReadRepo>.Cached`.

      config :project, <ReadRepo>.Cached,
        store: <ReadRepo>.Pg,
        ttl_ms: 300_000

  `store:` — модуль read-репозитория, `ttl_ms:` — положительное целое без дефолта. Читается
  в рантайме, на каждом обращении фасада: подмена реализации и TTL не требуют пересборки.
  Нарушение формы — `ArgumentError`.
  """
  @spec cache!(module()) :: keyword()

  def cache!(facade) when is_atom(facade) do
    app = otp_app()
    config = cache_config!(app, facade)
    store = Keyword.get(config, :store)
    ttl_ms = Keyword.get(config, :ttl_ms)

    unless is_atom(store) and not is_nil(store) do
      raise ArgumentError,
            "Core.Config: `config #{inspect(app)}, #{inspect(facade)}, store:` — " <>
              "ожидается модуль, получено #{inspect(store)}"
    end

    unless is_integer(ttl_ms) and ttl_ms > 0 do
      raise ArgumentError,
            "Core.Config: `config #{inspect(app)}, #{inspect(facade)}, ttl_ms:` — " <>
              "ожидается положительное целое, получено #{inspect(ttl_ms)}"
    end

    [store: store, ttl_ms: ttl_ms]
  end

  @doc """
  Реализация репозитория outbox: по той же конвенции, что и `repo!/1`, — `Core.Outbox.Repo.Pg`.

  Резолвится в рантайме, а не на компиляции: ключ читают и PromEx-плагин, и mix-задача,
  и макрос `Repo.Pg.StateStored` — запекание развело бы их по разным моментам чтения. Имя реализации
  при этом не упоминается статически: `Core.Outbox.Repo.Pg` ходит в `Core.Config` за `dao/0`,
  и ссылка отсюда замкнула бы цикл компиляции.
  """
  @spec outbox_repo() :: module()

  def outbox_repo, do: Application.get_env(@app, Core.Outbox.Repo, default_repo(Core.Outbox.Repo))

  @doc """
  Реализация порта хранилища ключей субъектов: по той же конвенции — `Core.Es.Personal.KeyStore.Pg`;
  подмена — `config :core, Core.Es.Personal.KeyStore, MyImpl`.

  Резолвится в рантайме, на каждом вызове фасада `Core.Es.Personal`: сборке ни реализация, ни её
  конфигурация не нужны.
  """
  @spec key_store() :: module()

  def key_store, do: Application.get_env(@app, Core.Es.Personal.KeyStore, default_repo(Core.Es.Personal.KeyStore))

  @doc """
  Реализация доменного времени `Core.Clock`: `config :core, clock:`, по умолчанию `Core.Clock.System`.

  Читается на каждый вызов `Core.Clock.now/0`: сборке реализация не нужна, а тест подменяет её
  строкой `config/test.exs` (`Core.Clock.Test`).
  """
  @spec clock() :: module()

  def clock, do: Application.get_env(@app, :clock, @default_clock)

  @doc "Часовой пояс приложения по умолчанию."
  @spec tz() :: String.t()

  def tz, do: Application.get_env(@app, :tz, @default_tz)

  @doc "Префикс имён telemetry-событий Core."
  @spec telemetry_prefix() :: [atom()]

  def telemetry_prefix do
    case Application.fetch_env(@app, :telemetry_prefix) do
      {:ok, prefix} when is_list(prefix) -> prefix
      _ -> [otp_app()]
    end
  end

  @doc """
  Репозитории приложения: его `:ecto_repos`.

  Читается на каждый вызов: сборке библиотеки конфигурация приложения не нужна.
  """
  @spec ecto_repos() :: [module()]

  def ecto_repos, do: Application.fetch_env!(otp_app(), :ecto_repos)

  @doc """
  Проверить конфигурацию целиком, до первого обращения к ней из рабочего кода.

  Звать из `start/2` приложения-потребителя: обязательные ключи заданы, `dao`
  и `codec` загружаются и экспортируют нужные функции, реализации `Core.Outbox.Repo` и
  `Core.Es.Personal.KeyStore` экспортируют колбэки, `clock` экспортирует `now/0`, `tz` известен
  системе.
  """
  @spec validate!() :: :ok

  def validate! do
    _ = otp_app()

    ensure_exports!(dao(), "config :core, dao:", transact: 1, in_transaction?: 0)
    ensure_exports!(codec(), "config :core, codec:", dump: 1, load: 2, load!: 2)

    ensure_exports!(
      outbox_repo(),
      "config :core, Core.Outbox.Repo,",
      Core.Outbox.Repo.behaviour_info(:callbacks)
    )

    ensure_exports!(
      key_store(),
      "config :core, Core.Es.Personal.KeyStore,",
      Core.Es.Personal.KeyStore.behaviour_info(:callbacks)
    )

    ensure_exports!(clock(), "config :core, clock:", now: 0)

    ensure_tz!(tz())

    :ok
  end

  # ---

  # Имя реализации вычисляется на компиляции из имени behaviour: `safe_concat` непригоден —
  # реализация компилируется позже call site, и атома её имени ещё может не быть.
  # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
  defp default_repo(behaviour), do: Module.concat(behaviour, Pg)

  defp cache_config!(app, facade) do
    case Application.fetch_env(app, facade) do
      {:ok, config} when is_list(config) ->
        if Keyword.keyword?(config) do
          config
        else
          raise ArgumentError,
                "Core.Config: `config #{inspect(app)}, #{inspect(facade)}` — " <>
                  "ожидается keyword, получено #{inspect(config)}"
        end

      {:ok, other} ->
        raise ArgumentError,
              "Core.Config: `config #{inspect(app)}, #{inspect(facade)}` — " <>
                "ожидается keyword, получено #{inspect(other)}"

      :error ->
        raise ArgumentError,
              "Core.Config: не задан `config #{inspect(app)}, #{inspect(facade)}, " <>
                "store: ..., ttl_ms: ...`"
    end
  end

  defp fetch!(key) do
    case Application.fetch_env(@app, key) do
      {:ok, value} ->
        value

      :error ->
        raise ArgumentError,
              "Core.Config: не задан `config :core, #{key}: ...` " <>
                "(контракт настроек — в docs `Core.Config` и README)"
    end
  end

  defp ensure_exports!(module, where, funs) do
    Code.ensure_loaded?(module) ||
      raise ArgumentError, "Core.Config: `#{where}` — модуль #{inspect(module)} не найден"

    Enum.each(funs, fn {fun, arity} ->
      Core.Helper.Module.exports?(module, fun, arity) ||
        raise ArgumentError,
              "Core.Config: `#{where}` — #{inspect(module)} " <>
                "не экспортирует #{fun}/#{arity}"
    end)
  end

  defp ensure_tz!(tz) do
    case DateTime.shift_zone(DateTime.utc_now(), tz) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        raise ArgumentError,
              "Core.Config: `config :core, tz: #{inspect(tz)}` — #{inspect(reason)}"
    end
  end
end
