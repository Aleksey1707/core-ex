defmodule Core.DAO.Savepoint do
  @moduledoc """
  SAVEPOINT внутри текущей транзакции Ecto и аннотация `@savepoint` над `def` и `defp`.

  Успех (`:ok` / `{:ok, _}`) — RELEASE; `{:error, _}` или исключение —
  ROLLBACK TO SAVEPOINT без аборта внешней транзакции.

  Владелец аннотации `Core.DefAnnotation` (ADR-0102): `use Core.DAO.Savepoint` ставит движок
  с атрибутом `@savepoint` и видами `[:def, :defp]`. Runtime один — `run/2`; своего `run/1`
  модуль не заводит.

  ## Значение

  - `@savepoint []` — дефолт: `dao` — `Core.Config.dao/0` в рантайме вызова;
  - `@savepoint dao: SomeDAO` — репозиторий транзакции и проверки «внутри транзакции».

  Голый `@savepoint` аннотацией не является: Elixir читает незаданный атрибут. Аннотировать без
  опций — `@savepoint []`.

  Значение — литеральный keyword; проверяется на сборке схемой `NimbleOptions` модуля.
  Не-keyword, неизвестный ключ, повтор ключа, `dao: nil` и неатомный `dao:` — `CompileError`
  `<label>: <fun>/<arity>: @savepoint: <сообщение>`; опции у `use` — `CompileError`
  `<label>: <сообщение>`. Аннотация относится к функции (имя и арность), а не к клаузе: атрибут
  ставится перед первой клаузой. `@doc` у `defp` не требуется.

  ## Исходы

  - результат тела не меняется: `:ok`, `{:ok, _}`, `{:error, _}`; `{:error, _}` откатывает шаг,
    исключение откатывает шаг и пробрасывается;
  - успех — RELEASE SAVEPOINT, внешняя транзакция остаётся открытой;
  - вызов вне открытой транзакции `dao` — `ArgumentError` с меткой `DAO.Savepoint`: Postgres
    отвечает на `SAVEPOINT` вне транзакции ошибкой, из которой не видно места вызова.

  ## Слои и место

  Порядок `use`: `Core.Options` → `Core.Otel.Span` → `Core.DAO.Savepoint` (первый `use` —
  внешний): схема опций проверяется до savepoint'а, span один на шаг.

  Аннотация ставится на функцию одного шага внутри уже открытой транзакции — построчную
  обработку пачки (`docs/rules/app/12-errors.md`): отказ шага не роняет транзакцию соседних
  строк. На usecase целиком и вместе с `@transact` — MUST NOT: savepoint в начале транзакции
  ничего не даёт, а при обратном порядке `use` вызов упирается в `ArgumentError`.

  Вложенный `repo.transact` savepoint'ом не является: Ecto не ставит SAVEPOINT, и откат
  внутреннего блока помечает на откат всю транзакцию.
  """

  @behaviour Core.DefAnnotation

  alias Core.DefAnnotation.Context
  alias Core.Helper

  require Logger

  @label "DAO.Savepoint"
  @definition_kinds ~w(def defp)a

  @value_schema [
    dao: [type: :atom, doc: "Репозиторий транзакции и проверки «внутри транзакции»."]
  ]

  @compiled_value NimbleOptions.new!(@value_schema)

  @type result :: :ok | {:ok, term()} | {:error, term()}

  # ===== подключение =====

  @doc "Подключить аннотацию `@savepoint` к `def` и `defp` модуля."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, [], [], @label)
    Helper.Opts.literal!(opts, [], @label)

    Core.DefAnnotation.install(__CALLER__, __MODULE__,
      attribute: :savepoint,
      label: @label,
      kinds: @definition_kinds
    )
  end

  # ===== аннотация =====

  @doc false
  @impl true
  @spec declare(Context.t()) :: Core.Result.t(term(), Core.DefAnnotation.reason())

  def declare(%Context{value: value}) do
    case validate(value) do
      {:ok, _opts} = ok -> ok
      {:error, reason} -> {:error, "@savepoint: #{reason}"}
    end
  end

  @doc false
  @impl true
  @spec wrap(Context.t(), term(), Macro.t()) :: Core.Result.t(Macro.t(), Core.DefAnnotation.reason())

  def wrap(%Context{}, opts, body) do
    {:ok,
     quote generated: true do
       Core.DAO.Savepoint.run(Core.Config.dao(unquote(opts[:dao])), fn -> unquote(body) end)
     end}
  end

  # ---

  defp validate(value) do
    if Keyword.keyword?(value) do
      with :ok <- unique_keys(value),
           {:ok, opts} <- nimble(value),
           :ok <- present_dao(opts),
           do: {:ok, opts}
    else
      {:error, "ожидается keyword-список опций, получено #{inspect(value)}"}
    end
  end

  defp unique_keys(value) do
    repeated =
      value
      |> Keyword.keys()
      |> Enum.frequencies()
      |> Enum.filter(fn {_key, count} -> count > 1 end)
      |> Enum.map(fn {key, _count} -> key end)

    if repeated == [],
      do: :ok,
      else: {:error, "повтор ключей: #{inspect(repeated)}"}
  end

  defp nimble(value) do
    case NimbleOptions.validate(value, @compiled_value) do
      {:ok, _opts} = ok -> ok
      {:error, error} -> {:error, Exception.message(error)}
    end
  end

  defp present_dao(opts) do
    case Keyword.fetch(opts, :dao) do
      :error -> :ok
      {:ok, nil} -> {:error, "dao: — модуль, получено nil"}
      {:ok, _dao} -> :ok
    end
  end

  # ===== savepoint =====

  @doc """
  Выполняет `fun` внутри SAVEPOINT на соединении `repo`.

  Вне открытой транзакции `run/2` бросает `ArgumentError`: Postgres отвечает на `SAVEPOINT`
  вне транзакции ошибкой, из которой не видно места вызова.
  """
  @spec run(Ecto.Repo.t(), (-> result())) :: result()

  def run(repo, fun) when is_function(fun, 0) do
    ensure_in_transaction!(repo)
    name = "sp_#{System.unique_integer([:positive, :monotonic])}"
    savepoint(repo, name)

    try do
      case fun.() do
        :ok = ok ->
          release(repo, name)
          ok

        {:ok, _} = ok ->
          release(repo, name)
          ok

        {:error, _} = error ->
          rollback_to(repo, name)
          error
      end
    rescue
      e ->
        stack = __STACKTRACE__
        safe_rollback_to(repo, name)
        reraise e, stack
    end
  end

  # ---

  defp ensure_in_transaction!(repo) do
    if repo.in_transaction?() do
      :ok
    else
      raise ArgumentError,
            "#{@label}: run вызван вне транзакции — SAVEPOINT возможен только внутри " <>
              "открытой транзакции"
    end
  end

  # Имя savepoint'а — "sp_<System.unique_integer>", внешний ввод сюда не попадает,
  # а имя savepoint'а по природе команды не параметризуется в SQL.
  # sobelow_skip ["SQL.Query"]
  defp savepoint(repo, name),
    do: Ecto.Adapters.SQL.query!(repo, "SAVEPOINT #{name}")

  # sobelow_skip ["SQL.Query"]
  defp release(repo, name),
    do: Ecto.Adapters.SQL.query!(repo, "RELEASE SAVEPOINT #{name}")

  # sobelow_skip ["SQL.Query"]
  defp rollback_to(repo, name),
    do: Ecto.Adapters.SQL.query!(repo, "ROLLBACK TO SAVEPOINT #{name}")

  defp safe_rollback_to(repo, name) do
    rollback_to(repo, name)
  rescue
    rollback_error ->
      Logger.error("Не удалось ROLLBACK TO SAVEPOINT #{name}: #{Exception.message(rollback_error)}")

      :ok
  end
end
