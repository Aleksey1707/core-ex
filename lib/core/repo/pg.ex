defmodule Core.Repo.Pg do
  @moduledoc """
  Generic PostgreSQL-реализация Repo behaviour: `use Core.Repo.Pg, ...`.

  Макрос генерирует методы, объявленные в `behaviour:`, каждый — `defoverridable`, и кладёт в
  вызывающий модуль конфиг `@pg` — `%Core.Repo.Pg.Config{}`. Реализации (`get/5`, `insert/4`,
  `save/4`, `version_error/4`, ...) публичны и принимают `@pg` первым аргументом — так их зовут
  модули, переопределившие метод.

  Точка переопределения записи — `persist/2,3`: `save/2,3` делегирует в него, а `persist` по
  умолчанию решает «insert или update» (`Repo.Pg.persist/5`) и зовёт **модульные** `insert`/
  `update`. Модуль, переопределивший `insert`/`update`, получает свой `save` без ручного
  переопределения. Поэтому `use Core.Repo.Pg` с `save` в `only:` требует `insert` и `update`
  в том же наборе — иначе выбор ветки не определено чем закончить.

  Макрос занимает в вызывающем модуле имена `@pg`, `@id_type`, `@entity_type` и
  `persist/2,3`; добавляет `alias Context/Pagination/Repo/Version` +
  `import Version, only: [is_version: 1]`.

  ## Опции

  Ключи и опции-литералы проверяются при раскрытии `use` (`docs/rules/20-agreements.md`, «Опции
  `use`»). Опции-выражения — `query:` (`from(…)`, `Specs.base_query()`), `to_entity:`, `to_model:`,
  `to_view:`, `to_id:`, `default_filters:` (захваты `&Mod.fun/1`): они проверяются в теле модуля,
  `query:` — Ecto-запросом или схемой, остальные — функцией арности 1. Остальные опции — литералы.

  ## Намеренное поведение

  - `insert/4` не применяет `default_filters`: в `INSERT` нет `WHERE`.
  - `insert/4` / `update/4` возвращают **входной** агрегат, а не декодированную строку. Сразу
    после записи у строки не прогружены `has_many`: её decode потерял бы детей, а на доменной
    валидации («список шагов не может быть пустым») мог бы упасть уже после успешной записи.
    Входной агрегат уходит и эталоном в `Repo.Sc` — регистрацией после commit, а не сразу:
    при откате транзакции эталон остался бы «как будто записано».
  - `find_many/4` отдаёт только найденные записи: и `not_found`, и `version_mismatch`
    отбрасываются молча. Строгий вариант — `get_many/4`.
  - `save/4` — политика записи вне макроса: выбирает между generic `insert/4` и `update/4`,
    потому что у вызывающего нет модуля реализации. Сгенерированный `save/2,3` идёт через
    `persist/2,3` и зовёт переопределённые в модуле `insert`/`update`.
  - Ни один метод не открывает транзакцию: `save/4` — это 2-3 запроса, `delete/5` — 2.
    Атомарность обеспечивает call site (`Core.DAO.Transact.run/3`).
  - `constraint_errors:` объявляется типом ограничения (`unique:` / `foreign_key:` / `check:` /
    `exclusion:`), а сверяется с `error_type` ошибки changeset: у `foreign_key_constraint/3` это
    `:foreign`, а не `:foreign_key`. Перевод делает макрос (`@error_types`) — иначе маппинг FK
    не совпал бы никогда. Соответствие деклараций `changeset/2` проверяет
    `Core.Repo.ConstraintErrorsCase`.
  - Незамапленный constraint и любой другой провал `changeset/2` — дыра в декларации, то есть
    ошибка программиста: наружу уходит `%Error{kind: :app, ns: :repo, code: :write_failed}`
    (в `detail` — `%{schema:, errors:}`), а не `%Ecto.Changeset{}`: контракт репозитория
    (`Core.Repo`) не знает про Ecto.

  ## Декодер строки: `to_entity:` или `to_view:`

  Write-репозиторий декодирует строку в агрегат на доменных Prim (`to_entity:`),
  read-репозиторий — в представление из примитивных значений (`to_view:`, см. `13-repos.md`).
  Опции взаимоисключающие; какая из них задана, видно по behaviour:

  | Behaviour | `to_entity:` | `to_view:` | `to_model:` |
  |---|---|---|---|
  | с `insert` / `update` / `save` | обязателен | запрещён | обязателен |
  | только чтение | допустим | допустим | не нужен |

  Guard по типу результата (аналог `@entity_type` для `insert`/`update`/`save`) у read-методов
  не заводится: представление никогда не приходит аргументом — на вход идут id, пагинация и
  `%Context{}`.
  """

  import Ecto.Query, only: [dynamic: 1, from: 2, exclude: 2]

  alias Core.Context
  alias Core.DAO.AfterCommit
  alias Core.Error
  alias Core.Helper
  alias Core.Pagination
  alias Core.Repo
  alias Core.Repo.Pg.Config
  alias Core.Result
  alias Core.Version

  require Error

  @label "Repo.Pg"
  @required_keys ~w(schema behaviour errors)a
  @optional_keys ~w(repo query default_filters to_entity to_model to_view to_id version_field
                    shadow_copy? id entity constraint_errors)a
  @expression_keys ~w(query to_entity to_model to_view to_id default_filters)a
  @known_error_codes ~w(not_found version_mismatch incomplete_result no_ids)a
  @constraint_types ~w(unique foreign_key check exclusion)a
  # Ecto кладёт в ошибку changeset не тип ограничения, а его error_type
  # (`Ecto.Changeset.add_constraint/7`): у `foreign_key_constraint/3` это `:foreign`,
  # у остальных совпадает с типом. Маппинг нормализуется к error_type на этапе компиляции.
  @error_types %{
    unique: :unique,
    foreign_key: :foreign,
    check: :check,
    exclusion: :exclusion
  }
  @insert_many_chunk_size 500

  # ===== объявление =====

  @doc "Реализовать Repo behaviour через PostgreSQL (generic CRUD)."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, @required_keys, @optional_keys, @label)
    opts = Helper.Opts.literal!(opts, @expression_keys, @label)

    shadow_copy? = shadow_copy!(Keyword.get(opts, :shadow_copy?, false))

    behaviour = Helper.Opts.module!(opts, :behaviour, @label)

    only =
      behaviour.behaviour_info(:callbacks)
      |> Enum.map(fn {name, _arity} -> name end)
      |> Enum.uniq()

    errors = errors!(opts)

    constraint_errors = normalize_constraint_errors!(Keyword.get(opts, :constraint_errors, []))
    validate_constraint_error_codes!(errors, constraint_errors, "#{@label}: constraint_errors")
    validate_mappers!(opts, only)
    validate_save_methods!(only)

    schema = Keyword.fetch!(opts, :schema)

    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote do
      @behaviour unquote(behaviour)

      only = unquote(only)

      @id_type unquote(Keyword.get(opts, :id))
      @entity_type unquote(Keyword.get(opts, :entity))

      @pg %Core.Repo.Pg.Config{
        dao: unquote(Keyword.get(opts, :repo)),
        module: unquote(behaviour),
        schema: unquote(schema),
        query: Core.Repo.Pg.query!(unquote(Keyword.get(opts, :query, schema))),
        default_filters: unquote(mapper_ast(opts, :default_filters, quote(do: &Core.Repo.Pg.always_true/1))),
        to_entity: unquote(decoder(opts)),
        to_model: unquote(mapper_ast(opts, :to_model, nil)),
        to_id: unquote(mapper_ast(opts, :to_id, quote(do: &Function.identity/1))),
        version_field: unquote(Keyword.get(opts, :version_field, :version)),
        shadow_copy?: unquote(shadow_copy?),
        errors: unquote(errors),
        constraint_errors: unquote(Macro.escape(constraint_errors))
      }

      alias Core.Context
      alias Core.Pagination
      alias Core.Repo
      alias Core.Version

      import Core.Version, only: [is_version: 1]

      @doc false
      @spec __constraint_errors__() :: {module(), %{{atom(), atom()} => atom()}}

      def __constraint_errors__, do: {@pg.schema, @pg.constraint_errors}

      if :get in only do
        @doc "Получить сущность по id и version."
        @impl true
        def get(id, version, %Context{} = context, opts \\ [])
            when (@id_type == nil or is_struct(id, @id_type)) and is_version(version) and
                   is_list(opts),
            do: Repo.Pg.get(@pg, id, version, context, opts)

        defoverridable get: 3, get: 4
      end

      if :get! in only do
        @doc "Получить сущность; при ошибке — raise."
        @impl true
        def get!(id, version, %Context{} = context, opts \\ [])
            when (@id_type == nil or is_struct(id, @id_type)) and is_version(version) and
                   is_list(opts),
            do: Repo.Pg.get!(@pg, id, version, context, opts)

        defoverridable get!: 3, get!: 4
      end

      if :list in only do
        @doc "Список сущностей в scope."
        @impl true
        def list(%Context{} = context, opts \\ []) when is_list(opts),
          do: Repo.Pg.list(@pg, context, opts)

        defoverridable list: 1, list: 2
      end

      if :page in only do
        @doc "Страница сущностей (limit/offset)."
        @impl true
        def page(
              %Pagination.Limit{} = limit,
              %Pagination.Offset{} = offset,
              %Context{} = context,
              opts \\ []
            )
            when is_list(opts),
            do: Repo.Pg.page(@pg, limit, offset, context, opts)

        defoverridable page: 3, page: 4
      end

      if :find_many in only do
        @doc "Найти сущности по парам id/version (без incomplete)."
        @impl true
        def find_many(pairs, %Context{} = context, opts \\ []) when is_list(opts),
          do: Repo.Pg.find_many(@pg, pairs, context, opts)

        defoverridable find_many: 2, find_many: 3
      end

      if :get_many in only do
        @doc "Получить все сущности по парам id/version."
        @impl true
        def get_many(pairs, %Context{} = context, opts \\ []) when is_list(opts),
          do: Repo.Pg.get_many(@pg, pairs, context, opts)

        defoverridable get_many: 2, get_many: 3
      end

      if :insert in only do
        @doc "Вставить сущность."
        @impl true
        def insert(entity, %Context{} = context, opts \\ [])
            when (@entity_type == nil or is_struct(entity, @entity_type)) and is_list(opts),
            do: Repo.Pg.insert(@pg, entity, context, opts)

        defoverridable insert: 2, insert: 3
      end

      if :update in only do
        @doc "Обновить сущность."
        @impl true
        def update(entity, %Context{} = context, opts \\ [])
            when (@entity_type == nil or is_struct(entity, @entity_type)) and is_list(opts),
            do: Repo.Pg.update(@pg, entity, context, opts)

        defoverridable update: 2, update: 3
      end

      if :save in only do
        @doc "Сохранить сущность (insert или update)."
        @impl true
        def save(entity, %Context{} = context, opts \\ [])
            when (@entity_type == nil or is_struct(entity, @entity_type)) and is_list(opts),
            do: persist(entity, context, opts)

        @doc "Выбрать insert или update по факту строки; точка переопределения записи."
        def persist(entity, %Context{} = context, opts \\ [])
            when (@entity_type == nil or is_struct(entity, @entity_type)) and is_list(opts),
            do: Repo.Pg.persist(@pg, __MODULE__, entity, context, opts)

        defoverridable save: 2, save: 3, persist: 2, persist: 3
      end

      if :delete in only do
        @doc "Удалить сущность по id и version."
        @impl true
        def delete(id, version, %Context{} = context, opts \\ [])
            when (@id_type == nil or is_struct(id, @id_type)) and is_version(version) and
                   is_list(opts),
            do: Repo.Pg.delete(@pg, id, version, context, opts)

        defoverridable delete: 3, delete: 4
      end

      if :exists? in only do
        @doc "Проверить существование по id и version."
        @impl true
        def exists?(id, version, %Context{} = context, opts \\ [])
            when (@id_type == nil or is_struct(id, @id_type)) and is_version(version) and
                   is_list(opts),
            do: Repo.Pg.exists?(@pg, id, version, context, opts)

        defoverridable exists?: 3, exists?: 4
      end

      if :exists_all? in only do
        @doc "Проверить существование всех пар id/version."
        @impl true
        def exists_all?(pairs, %Context{} = context, opts \\ []) when is_list(opts),
          do: Repo.Pg.exists_all?(@pg, pairs, context, opts)

        defoverridable exists_all?: 2, exists_all?: 3
      end

      if :count in only do
        @doc "Число сущностей в scope."
        @impl true
        def count(%Context{} = context, opts \\ []) when is_list(opts),
          do: Repo.Pg.count(@pg, context, opts)

        defoverridable count: 1, count: 2
      end
    end
  end

  @doc "Фильтр по умолчанию: без ограничений (дефолт опции `default_filters:`)."
  @spec always_true(Context.t()) :: true

  def always_true(_context), do: true

  @doc false
  @spec mapper!(term(), atom()) :: (term() -> term())

  def mapper!(fun, _key) when is_function(fun, 1), do: fun

  def mapper!(other, key) do
    Helper.Opts.reject!(
      "#{@label}: #{key}",
      "ожидается захват функции арности 1 (`&Mod.fun/1`), получено #{inspect(other)}"
    )
  end

  @doc false
  @spec query!(term()) :: Ecto.Queryable.t()

  def query!(query) do
    if Ecto.Queryable.impl_for(query),
      do: query,
      else: Helper.Opts.reject!("#{@label}: query", "ожидается Ecto-запрос или схема, получено #{inspect(query)}")
  end

  # ---

  defp shadow_copy!(shadow_copy?) when is_boolean(shadow_copy?), do: shadow_copy?

  defp shadow_copy!(other),
    do: Helper.Opts.reject!("#{@label}: shadow_copy?", "ожидается boolean, получено #{inspect(other)}")

  defp decoder(opts) do
    case Keyword.has_key?(opts, :to_view) do
      true -> mapper_ast(opts, :to_view, nil)
      false -> mapper_ast(opts, :to_entity, nil)
    end
  end

  defp mapper_ast(opts, key, default) do
    case Keyword.fetch(opts, key) do
      {:ok, fun} -> quote(do: Core.Repo.Pg.mapper!(unquote(fun), unquote(key)))
      :error -> default
    end
  end

  # Пара декодер/энкодер строки против набора методов behaviour. `to_view:` — декодер read-пути:
  # у behaviour с записью его быть не может, а `to_model:` наоборот обязателен (без него нечем
  # собрать строку). Read-only behaviour `to_model:` принимает и игнорирует.
  defp validate_mappers!(opts, only) do
    write? = Enum.any?(only, &(&1 in Repo.write_methods()))

    validate_decoder!(opts)
    validate_encoder!(opts, write?)
    validate_shadow_copy!(opts)
  end

  defp validate_decoder!(opts) do
    opts
    |> Keyword.take(~w(to_entity to_view)a)
    |> Keyword.keys()
    |> Enum.uniq()
    |> ensure_single_decoder!()
  end

  defp ensure_single_decoder!([_one]), do: :ok

  defp ensure_single_decoder!([]) do
    Helper.Opts.reject!(
      "#{@label}: to_entity/to_view",
      "нужен декодер строки — to_entity: (write) или to_view: (read)"
    )
  end

  defp ensure_single_decoder!(_entity_and_view) do
    Helper.Opts.reject!("#{@label}: to_entity/to_view", "взаимоисключающие (write — агрегат, read — View)")
  end

  # Эталон в `Repo.Sc` — механизм write-пути: на чтении он получил бы представление
  # (`Repo.Sc.put/2` требует `id`), а сверять его при записи всё равно не с чем.
  defp validate_shadow_copy!(opts) do
    if Keyword.has_key?(opts, :to_view) and Keyword.get(opts, :shadow_copy?) == true do
      Helper.Opts.reject!(
        "#{@label}: shadow_copy?",
        "недопустим с to_view: — read-путь не кладёт представление эталоном в Repo.Sc"
      )
    end

    :ok
  end

  # `save` выбирает между `insert` и `update`: без одной из веток вызов не определено чем
  # закончить, поэтому набор методов проверяется до генерации.
  defp validate_save_methods!(only) do
    if :save in only do
      case ~w(insert update)a -- only do
        [] ->
          :ok

        missing ->
          Helper.Opts.reject!(
            "#{@label}: only",
            "save выбирает между insert и update — вместе с save нужны #{inspect(missing)}"
          )
      end
    end

    :ok
  end

  defp validate_encoder!(opts, true) do
    if Keyword.has_key?(opts, :to_view),
      do: Helper.Opts.reject!("#{@label}: to_view", "недопустим для behaviour с insert/update/save")

    unless Keyword.has_key?(opts, :to_model),
      do: Helper.Opts.reject!("#{@label}: to_model", "обязателен для behaviour с insert/update/save")

    :ok
  end

  defp validate_encoder!(_opts, false), do: :ok

  defp errors!(opts) do
    errors = Helper.Opts.module!(opts, :errors, @label, exports: [domain: 3])
    Enum.each(@known_error_codes, &Helper.Opts.error_code!(errors, &1, "#{@label}: errors"))
    errors
  end

  # ===== ошибки ограничений =====

  @doc false
  # Ключ результата — `{error_type, field}`, а не `{тип ограничения, field}`: сверка идёт с
  # `opts[:constraint]` ошибки changeset, куда Ecto пишет error_type (см. `@error_types`).
  @spec normalize_constraint_errors!(term()) :: %{{atom(), atom()} => atom()}

  def normalize_constraint_errors!(raw) when is_list(raw) do
    unless Keyword.keyword?(raw),
      do: Helper.Opts.reject!("#{@label}: constraint_errors", "ожидается keyword [type: [field: code]]")

    Enum.reduce(raw, %{}, &put_constraint_type/2)
  end

  def normalize_constraint_errors!(other) do
    Helper.Opts.reject!("#{@label}: constraint_errors", "ожидается keyword, получено #{inspect(other)}")
  end

  @doc false
  @spec validate_constraint_error_codes!(module(), %{optional(term()) => atom()}, String.t()) :: :ok

  def validate_constraint_error_codes!(errors, mapping, where) do
    mapping
    |> Map.values()
    |> Enum.uniq()
    |> Enum.each(&Helper.Opts.error_code!(errors, &1, where))

    :ok
  end

  @doc """
  Ошибки changeset как `%{поле => [текст]}`.

  Подставляет значения опций в шаблоны Ecto (`"should be at least %{count} character(s)"`).
  """
  @spec changeset_errors(Ecto.Changeset.t()) :: %{atom() => [String.t()]}

  def changeset_errors(%Ecto.Changeset{} = changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts
        |> Keyword.get(String.to_existing_atom(key), key)
        |> to_string()
      end)
    end)
  end

  @doc false
  @spec match_constraint_error(Ecto.Changeset.t(), %{{atom(), atom()} => atom()}) ::
          {:ok, atom(), atom()} | :error

  def match_constraint_error(%Ecto.Changeset{}, mapping) when mapping == %{}, do: :error

  def match_constraint_error(%Ecto.Changeset{errors: errors}, mapping) do
    Enum.find_value(errors, :error, fn
      {field, {_msg, opts}} when is_list(opts) ->
        type = Keyword.get(opts, :constraint)

        case type && Map.fetch(mapping, {type, field}) do
          {:ok, code} -> {:ok, code, field}
          _ -> nil
        end

      _ ->
        nil
    end)
  end

  # ---

  defp put_constraint_type({type, fields}, acc) do
    unless type in @constraint_types do
      Helper.Opts.reject!(
        "#{@label}: constraint_errors",
        "неизвестный тип #{inspect(type)}, допустимы #{inspect(@constraint_types)}"
      )
    end

    unless is_list(fields) and Keyword.keyword?(fields) do
      Helper.Opts.reject!(
        "#{@label}: constraint_errors",
        "для #{inspect(type)} ожидается keyword [field: code], получено #{inspect(fields)}"
      )
    end

    Enum.reduce(fields, acc, &put_constraint_field(type, &1, &2))
  end

  defp put_constraint_field(type, {field, code}, acc) do
    unless is_atom(field) and is_atom(code) do
      Helper.Opts.reject!(
        "#{@label}: constraint_errors",
        "field и code должны быть атомами, получено #{inspect({field, code})}"
      )
    end

    key = {Map.fetch!(@error_types, type), field}

    if Map.has_key?(acc, key),
      do: Helper.Opts.reject!("#{@label}: constraint_errors", "дубликат #{inspect({type, field})}")

    Map.put(acc, key, code)
  end

  # ===== CRUD =====

  @doc """
  Ecto-репозиторий конфига: явный `repo:` либо `Core.Config.dao()`.

  Резолв рантаймовый: без `repo:` макрос не имеет права требовать конфигурацию
  потребителя на этапе компиляции (`10-architecture.md`).
  """
  @spec dao(Config.t()) :: module()

  def dao(%{dao: nil}), do: Core.Config.dao()
  def dao(%{dao: dao}), do: dao

  @doc "Получить сущность по id и version."
  @spec get(Config.t(), term(), Version.expected(), Context.t(), Repo.opts()) ::
          Result.t(struct())

  def get(pg, id, version, context, opts \\ []) do
    db_id = pg.to_id.(id)

    case dao(pg).one(from(x in read_scope(pg, context), where: x.id == ^db_id), opts) do
      nil ->
        {:error, pg.errors.domain(pg.module, :not_found, id)}

      row ->
        case version_error(pg, id, row, version) do
          nil -> {:ok, put_baseline(pg, pg.to_entity.(row), context)}
          error -> {:error, error}
        end
    end
  end

  @doc "Получить сущность; при ошибке — raise."
  @spec get!(Config.t(), term(), Version.expected(), Context.t(), Repo.opts()) :: struct()

  def get!(pg, id, version, context, opts \\ []) do
    Result.unwrap!(get(pg, id, version, context, opts))
  end

  @doc """
  Получить сущность по произвольному фильтру (альтернативный ключ).

  `filter` — `dynamic`, который добавляется к `read_scope` (query + `default_filters`);
  `detail` попадает в `not_found` / `version_mismatch` вместо id.
  """
  @spec get_by(
          Config.t(),
          Ecto.Query.dynamic_expr(),
          term(),
          Version.expected(),
          Context.t(),
          Repo.opts()
        ) :: Result.t(struct())

  def get_by(pg, filter, detail, version, context, opts \\ []) do
    case dao(pg).one(from(x in read_scope(pg, context), where: ^filter), opts) do
      nil ->
        {:error, pg.errors.domain(pg.module, :not_found, detail)}

      row ->
        case version_error(pg, detail, row, version) do
          nil -> {:ok, put_baseline(pg, pg.to_entity.(row), context)}
          error -> {:error, error}
        end
    end
  end

  @doc "Список сущностей в scope."
  @spec list(Config.t(), Context.t(), Repo.opts()) :: [struct()]

  def list(pg, context, opts \\ []) do
    dao(pg).all(read_scope(pg, context), opts)
    |> Enum.map(&put_baseline(pg, pg.to_entity.(&1), context))
  end

  @doc """
  Список сущностей по произвольному фильтру (альтернативный ключ).

  Сиблинг `get_by/6` для выборки пачкой: `filter` — `dynamic`, который добавляется
  к `read_scope` (query + `default_filters`). Отсутствующие ключи просто не попадают
  в результат — это `find`-семантика, не `get`.
  """
  @spec list_by(Config.t(), Ecto.Query.dynamic_expr(), Context.t(), Repo.opts()) :: [struct()]

  def list_by(pg, filter, context, opts \\ []) do
    from(x in read_scope(pg, context), where: ^filter)
    |> then(&dao(pg).all(&1, opts))
    |> Enum.map(&put_baseline(pg, pg.to_entity.(&1), context))
  end

  @doc "Страница сущностей (limit/offset)."
  @spec page(Config.t(), Pagination.Limit.t(), Pagination.Offset.t(), Context.t(), Repo.opts()) ::
          Pagination.Result.t(struct())

  def page(pg, %Pagination.Limit{} = limit, %Pagination.Offset{} = offset, context, opts \\ []),
    do: page_by(pg, dynamic(true), limit, offset, context, opts)

  @doc """
  Страница сущностей по произвольному фильтру (limit/offset).

  Сиблинг `list_by/4` для выборки страницами: `filter` — тот же `dynamic`, добавляемый к
  `read_scope`, и `total` считается по нему же, а не по всему scope.
  """
  @spec page_by(
          Config.t(),
          Ecto.Query.dynamic_expr(),
          Pagination.Limit.t(),
          Pagination.Offset.t(),
          Context.t(),
          Repo.opts()
        ) :: Pagination.Result.t(struct())

  def page_by(pg, filter, %Pagination.Limit{} = limit, %Pagination.Offset{} = offset, context, opts \\ []) do
    items =
      from(x in read_scope(pg, context),
        where: ^filter,
        limit: ^Pagination.Limit.value(limit),
        offset: ^Pagination.Offset.value(offset)
      )
      |> then(&dao(pg).all(&1, opts))
      |> Enum.map(&put_baseline(pg, pg.to_entity.(&1), context))

    total = dao(pg).aggregate(from(x in write_scope(pg, context), where: ^filter), :count, opts)

    Pagination.Result.new(items, total)
  end

  @doc "Найти сущности по парам id/version (без incomplete)."
  @spec find_many(Config.t(), [{term(), Version.expected()}], Context.t(), Repo.opts()) ::
          Result.t([struct()])

  def find_many(pg, pairs, context, opts \\ []) do
    with :ok <- ensure_non_empty(pg, pairs) do
      {resolved, _not_found, _mismatched} =
        fetch_many(pg, pairs, read_scope(pg, context), opts)

      {:ok, Enum.map(resolved, &put_baseline(pg, pg.to_entity.(&1), context))}
    end
  end

  @doc "Получить все сущности по парам id/version."
  @spec get_many(Config.t(), [{term(), Version.expected()}], Context.t(), Repo.opts()) ::
          Result.t([struct()])

  def get_many(pg, pairs, context, opts \\ []) do
    with :ok <- ensure_non_empty(pg, pairs) do
      case fetch_many(pg, pairs, read_scope(pg, context), opts) do
        {resolved, [], []} ->
          {:ok, Enum.map(resolved, &put_baseline(pg, pg.to_entity.(&1), context))}

        {_resolved, not_found, mismatched} ->
          {:error,
           pg.errors.domain(pg.module, :incomplete_result, %{
             not_found: not_found,
             version_mismatch: mismatched
           })}
      end
    end
  end

  @doc "Проверить существование по id и version."
  @spec exists?(Config.t(), term(), Version.expected(), Context.t(), Repo.opts()) ::
          Result.t(boolean())

  def exists?(pg, id, version, context, opts \\ [])

  def exists?(pg, id, :current, context, opts) when is_list(opts) do
    db_id = pg.to_id.(id)
    {:ok, dao(pg).exists?(from(x in write_scope(pg, context), where: x.id == ^db_id), opts)}
  end

  def exists?(pg, id, %Version{} = version, context, opts) when is_list(opts) do
    db_id = pg.to_id.(id)

    case dao(pg).one(from(x in write_scope(pg, context), where: x.id == ^db_id), opts) do
      nil ->
        {:ok, false}

      row ->
        case version_error(pg, id, row, version) do
          nil -> {:ok, true}
          error -> {:error, error}
        end
    end
  end

  @doc "Проверить существование всех пар id/version."
  @spec exists_all?(Config.t(), [{term(), Version.expected()}], Context.t(), Repo.opts()) ::
          Result.t(boolean())

  def exists_all?(pg, pairs, context, opts \\ []) do
    with :ok <- ensure_non_empty(pg, pairs) do
      case fetch_many(pg, pairs, write_scope(pg, context), opts) do
        {_resolved, not_found, []} ->
          {:ok, not_found == []}

        {_resolved, _not_found, mismatched} ->
          {:error, pg.errors.domain(pg.module, :version_mismatch, mismatched)}
      end
    end
  end

  @doc "Число сущностей в scope."
  @spec count(Config.t(), Context.t(), Repo.opts()) :: non_neg_integer()

  def count(pg, context, opts \\ []),
    do: dao(pg).aggregate(write_scope(pg, context), :count, opts)

  @doc "Вставить сущность; вернуть её же и положить эталоном в `Repo.Sc` после commit."
  @spec insert(Config.t(), struct(), Context.t(), Repo.opts()) ::
          Result.t(struct())

  def insert(pg, entity, context, opts \\ []) do
    case raw_insert(pg, entity, context, opts) do
      {:ok, _row} -> {:ok, put_baseline_after_commit(pg, entity, context)}
      {:error, _} = error -> error
    end
  end

  @doc "Обновить сущность; вернуть её же и положить эталоном в `Repo.Sc` после commit."
  @spec update(Config.t(), struct(), Context.t(), Repo.opts()) ::
          Result.t(struct())

  def update(pg, entity, context, opts \\ []) do
    case raw_update(pg, entity, context, opts) do
      {:ok, _row} -> {:ok, put_baseline_after_commit(pg, entity, context)}
      :unchanged -> {:ok, entity}
      {:error, _} = error -> error
    end
  end

  @doc """
  Вставить пачку сущностей одним `insert_all`; вернуть число записанных строк.

  Для массовой первичной загрузки: строки собираются через `to_model` и `changeset/2`
  (нужен cast wire-значений в типы колонок — `insert_all` их не приводит), после чего
  пишутся без построчного `SELECT` и без декодирования обратно в domain.

  `on_conflict: :nothing` по **любому** уникальному ограничению таблицы: повторный
  прогон той же выгрузки — no-op, а не падение. Обновлять существующие строки этот
  путь не умеет **намеренно** — изменение состояния идёт через `update/4` под
  проверкой версии.

  Эталон в `Repo.Sc` не кладётся: пачка не читалась, сверять её не с чем.
  """
  @spec insert_many(Config.t(), [struct()], Context.t(), Repo.opts()) :: non_neg_integer()

  def insert_many(pg, entities, context, opts \\ [])

  def insert_many(_pg, [], %Context{}, opts) when is_list(opts), do: 0

  def insert_many(pg, entities, %Context{}, opts) when is_list(entities) and is_list(opts) do
    {chunk_size, query_opts} = Keyword.pop(opts, :chunk_size, @insert_many_chunk_size)

    entities
    |> Enum.chunk_every(chunk_size)
    |> Enum.reduce(0, fn chunk, acc -> acc + insert_chunk(pg, chunk, query_opts) end)
  end

  @doc "Удалить сущность по id и version."
  @spec delete(Config.t(), term(), Version.expected(), Context.t(), Repo.opts()) ::
          Result.unit()

  def delete(pg, id, version, context, opts \\ []) do
    db_id = pg.to_id.(id)
    scope = from(x in write_scope(pg, context), where: x.id == ^db_id)

    case dao(pg).one(scope, opts) do
      nil ->
        {:error, pg.errors.domain(pg.module, :not_found, id)}

      row ->
        case version_error(pg, id, row, version) do
          nil -> delete_scope(pg, id, versioned_scope(pg, scope, version), version, opts)
          error -> {:error, error}
        end
    end
  end

  @doc "Сохранить сущность (insert или update)."
  @spec save(Config.t(), struct(), Context.t(), Repo.opts()) ::
          Result.t(struct())

  def save(pg, entity, context, opts \\ []) do
    case exists_for_write?(pg, entity, context, opts) do
      {:ok, true} -> update(pg, entity, context, opts)
      {:ok, false} -> insert(pg, entity, context, opts)
    end
  end

  @doc false
  @spec persist(Config.t(), module(), struct(), Context.t(), Repo.opts()) ::
          Result.t(struct())

  def persist(pg, module, entity, context, opts) do
    case exists_for_write?(pg, entity, context, opts) do
      {:ok, true} -> module.update(entity, context, opts)
      {:ok, false} -> module.insert(entity, context, opts)
    end
  end

  @doc false
  @spec exists_for_write?(Config.t(), struct(), Context.t(), Repo.opts()) ::
          Result.t(boolean())

  def exists_for_write?(pg, entity, context, opts) do
    if baseline(pg, entity, context) != nil,
      do: {:ok, true},
      else: exists?(pg, entity.id, :current, context, opts)
  end

  @doc "Ошибка несовпадения версии строки с ожидаемой, либо `nil`."
  @spec version_error(Config.t(), term(), struct(), Version.expected()) :: Error.t() | nil

  def version_error(pg, id, row, version) do
    if version_matches?(pg, row, version) do
      nil
    else
      actual = Map.fetch!(row, pg.version_field)

      pg.errors.domain(pg.module, :version_mismatch, %{
        id: id,
        expected: version,
        actual: actual,
        source: :expected
      })
    end
  end

  @doc """
  Scope чтения: `query:` под `default_filters:`.

  Публичен, потому что кастомные методы репозитория (выборка по альтернативному ключу,
  агрегаты) обязаны строить запрос **поверх** него: собранный мимо scope запрос молча
  обходит `default_filters` — то есть soft-delete и ACL-фильтры.
  """
  @spec read_scope(Config.t(), Context.t()) :: Ecto.Query.t()

  def read_scope(%{query: query, default_filters: default_filters}, context) do
    from(x in query, where: ^default_filters.(context))
  end

  @doc """
  Эталон сущности из `Repo.Sc` — состояние на момент последнего чтения или успешной записи.

  `nil` при `shadow_copy?: false`, при выключенном кэше и когда эталон ещё не положен.
  """
  @spec baseline(Config.t(), struct(), Context.t()) :: struct() | nil

  def baseline(%{shadow_copy?: false}, _entity, _context), do: nil
  def baseline(%{shadow_copy?: true}, %mod{id: id}, context), do: Repo.Sc.find(context, mod, id)

  @doc """
  Положить сущность эталоном в `Repo.Sc` и вернуть её.

  No-op при `shadow_copy?: false`.
  """
  @spec put_baseline(Config.t(), struct(), Context.t()) :: struct()

  def put_baseline(%{shadow_copy?: false}, entity, _context), do: entity
  def put_baseline(%{shadow_copy?: true}, entity, context), do: Repo.Sc.put(context, entity)

  # ---

  # Эталон кладётся после commit: при откате транзакции он остался бы «как будто записано»,
  # и следующая запись по этому контексту считала бы diff от несуществующего состояния.
  defp put_baseline_after_commit(pg, entity, context) do
    AfterCommit.register(fn -> put_baseline(pg, entity, context) end)

    entity
  end

  defp raw_insert(pg, entity, _context, opts) do
    changeset = pg.schema.changeset(struct(pg.schema), pg.to_model.(entity))

    case dao(pg).insert(changeset, opts) do
      {:ok, _} = ok -> ok
      {:error, %Ecto.Changeset{} = failed} -> map_constraint_error(pg, failed, entity)
    end
  end

  # Состояние совпало с эталоном — писать нечего, но «успех» без запроса скрыл бы
  # удаление строки после чтения, ACL-скоуп и расхождение версии: проверяем их SELECT'ом
  # в том же write_scope, что и обычный UPDATE.
  defp raw_update(pg, entity, context, opts) do
    if baseline(pg, entity, context) == entity,
      do: verify_unchanged(pg, entity, context, opts),
      else: do_raw_update(pg, entity, context, opts)
  end

  defp verify_unchanged(pg, entity, context, opts) do
    db_id = pg.to_id.(entity.id)

    case dao(pg).one(from(x in write_scope(pg, context), where: x.id == ^db_id), opts) do
      nil -> {:error, pg.errors.domain(pg.module, :not_found, entity.id)}
      base -> unchanged_or_stale(pg, entity, base, context)
    end
  end

  defp unchanged_or_stale(pg, entity, base, context) do
    case stale_error(pg, entity, base, context) do
      nil -> :unchanged
      error -> {:error, error}
    end
  end

  defp do_raw_update(pg, entity, context, opts) do
    attrs = pg.to_model.(entity)

    case dao(pg).one(from(x in write_scope(pg, context), where: x.id == ^attrs.id), opts) do
      nil -> {:error, pg.errors.domain(pg.module, :not_found, entity.id)}
      base -> update_checked(pg, entity, base, attrs, context, opts)
    end
  end

  # Две разные гонки: чужой commit между чтением агрегата доменом и этой записью ловится
  # сверкой с эталоном `Repo.Sc`, чужой commit между этим SELECT и UPDATE — фильтром по
  # прочитанной версии (иначе UPDATE ... WHERE id = ? затёр бы его молча).
  defp update_checked(pg, entity, base, attrs, context, opts) do
    case stale_error(pg, entity, base, context) do
      nil ->
        changeset = lock_version(pg, pg.schema.changeset(base, attrs), base)
        persist_update(pg, entity, changeset, opts)

      error ->
        {:error, error}
    end
  end

  defp stale_error(pg, entity, base, context) do
    case baseline(pg, entity, context) do
      nil -> nil
      baseline -> expected_version_error(pg, entity, base, Map.get(baseline, pg.version_field))
    end
  end

  defp expected_version_error(pg, entity, base, %Version{} = expected) do
    if Map.has_key?(base, pg.version_field),
      do: version_error(pg, entity.id, base, expected),
      else: nil
  end

  defp expected_version_error(_pg, _entity, _base, _absent), do: nil

  defp lock_version(pg, %Ecto.Changeset{} = changeset, base) do
    case Map.get(base, pg.version_field) do
      nil -> changeset
      current -> %{changeset | filters: Map.put(changeset.filters, pg.version_field, current)}
    end
  end

  defp persist_update(pg, entity, changeset, opts) do
    case dao(pg).update(changeset, opts) do
      {:ok, row} ->
        {:ok, row}

      {:error, %Ecto.Changeset{} = failed} ->
        map_constraint_error(pg, failed, entity)
    end
  rescue
    Ecto.StaleEntryError ->
      detail = %{
        id: entity.id,
        expected: Map.get(entity, pg.version_field),
        actual: :stale,
        source: :expected
      }

      {:error, pg.errors.domain(pg.module, :version_mismatch, detail)}
  end

  # Версия проверена по прочитанной строке, но между SELECT и DELETE могла пройти
  # конкурентная запись: без предиката в самом DELETE она была бы затёрта молча.
  defp versioned_scope(_pg, scope, :current), do: scope

  defp versioned_scope(pg, scope, %Version{} = version) do
    expected = Version.value(version)
    from(x in scope, where: field(x, ^pg.version_field) == ^expected)
  end

  defp delete_scope(pg, id, scope, version, opts) do
    case dao(pg).delete_all(scope, opts) do
      {0, _} -> {:error, delete_miss_error(pg, id, version)}
      {_deleted, _} -> :ok
    end
  end

  defp delete_miss_error(pg, id, :current), do: pg.errors.domain(pg.module, :not_found, id)

  defp delete_miss_error(pg, id, %Version{} = version) do
    detail = %{id: id, expected: version, actual: :stale, source: :expected}
    pg.errors.domain(pg.module, :version_mismatch, detail)
  end

  defp map_constraint_error(pg, changeset, entity) do
    case match_constraint_error(changeset, pg.constraint_errors) do
      {:ok, code, field} ->
        {:error, pg.errors.domain(pg.module, code, constraint_input(entity, changeset, field))}

      :error ->
        {:error, write_failed_error(pg, changeset)}
    end
  end

  # Незамапленный constraint или провал `changeset/2` — дыра в декларации `constraint_errors:`
  # либо в `to_model`, то есть ошибка программиста: наружу уходит `%Error{kind: :app}`,
  # а не `%Ecto.Changeset{}` — контракт репозитория не знает про Ecto.
  defp write_failed_error(pg, changeset) do
    Error.app(pg.module,
      code: :write_failed,
      ns: :repo,
      message: "Запись не выполнена",
      detail: %{schema: pg.schema, errors: changeset_errors(changeset)}
    )
  end

  defp constraint_input(entity, changeset, field) do
    case Map.fetch(entity, field) do
      {:ok, value} -> value
      :error -> Ecto.Changeset.get_field(changeset, field)
    end
  end

  defp fetch_many(pg, pairs, scope, opts) do
    db_ids =
      pairs
      |> Enum.map(fn {id, _version} -> pg.to_id.(id) end)
      |> Enum.uniq()

    rows_by_db_id =
      dao(pg).all(from(x in scope, where: x.id in ^db_ids), opts)
      |> Map.new(&{&1.id, &1})

    {resolved, not_found, mismatched} =
      Enum.reduce(pairs, {[], [], []}, &accumulate_pair(pg, &1, &2, rows_by_db_id))

    {Enum.reverse(resolved), Enum.reverse(not_found), Enum.reverse(mismatched)}
  end

  defp accumulate_pair(pg, {id, version}, {resolved, not_found, mismatched}, rows_by_db_id) do
    case Map.fetch(rows_by_db_id, pg.to_id.(id)) do
      :error ->
        {resolved, [id | not_found], mismatched}

      {:ok, row} ->
        if version_matches?(pg, row, version) do
          {[row | resolved], not_found, mismatched}
        else
          actual = Map.fetch!(row, pg.version_field)
          detail = %{id: id, expected: version, actual: actual, source: :expected}
          {resolved, not_found, [detail | mismatched]}
        end
    end
  end

  # `ON CONFLICT DO NOTHING` без `conflict_target` покрывает **любое** уникальное
  # ограничение таблицы, а не только первичный ключ. Это существенно там, где
  # идентичность агрегата генерируется, а естественный ключ живёт в отдельном
  # уникальном индексе: повторная строка конфликтует по нему, а не по `id`.
  defp insert_chunk(pg, chunk, opts) do
    rows = Enum.map(chunk, &insert_many_row(pg, &1))
    {count, _} = dao(pg).insert_all(pg.schema, rows, [on_conflict: :nothing] ++ opts)

    count
  end

  # `insert_all` не приводит значения к типам колонок, а `to_model` отдаёт wire-формат
  # (строки uuid, `%Date{}` внутри jsonb). Прогон через changeset переиспользует тот же
  # cast, что и построчный `insert/4`, — иначе два пути записи разошлись бы по формату.
  defp insert_many_row(pg, entity) do
    pg.schema
    |> struct()
    |> pg.schema.changeset(pg.to_model.(entity))
    |> Ecto.Changeset.apply_action!(:insert)
    |> Map.take(insert_many_fields(pg))
  end

  defp insert_many_fields(pg) do
    :fields
    |> pg.schema.__schema__()
    |> Enum.reject(&(&1 in pg.schema.__schema__(:virtual_fields)))
  end

  defp write_scope(pg, context) do
    pg
    |> read_scope(context)
    |> exclude(:order_by)
    |> exclude(:preload)
    |> exclude(:select)
  end

  defp version_matches?(_pg, _row, :current), do: true

  defp version_matches?(pg, row, %Version{} = expected),
    do: Map.fetch!(row, pg.version_field) == Version.value(expected)

  defp ensure_non_empty(pg, []) do
    {:error, pg.errors.domain(pg.module, :no_ids, [])}
  end

  defp ensure_non_empty(_pg, _pairs), do: :ok
end
