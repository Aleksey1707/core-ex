defmodule Core.Repo.PgTest do
  use ExUnit.Case,
    async: true

  alias Core.Context
  alias Core.Error
  alias Core.Repo.Pg.Config
  alias Core.Version

  require Error

  defmodule FakeSchema do
    defstruct []
  end

  defmodule FakeId do
    defstruct [:value]
  end

  defmodule OtherId do
    defstruct [:value]
  end

  defmodule Errors do
    @ns :test

    def ns, do: @ns

    def domain(module, code, detail), do: domain(module, code, detail, nil)

    def domain(module, :not_found = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Запись не найдена",
        detail: detail
      )
    end

    def domain(module, :version_mismatch = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Версия записи не совпадает с ожидаемой",
        detail: detail
      )
    end

    def domain(module, :incomplete_result = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Не удалось получить все запрошенные записи",
        detail: detail
      )
    end

    def domain(module, :no_ids = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Список идентификаторов не может быть пустым",
        detail: detail
      )
    end
  end

  defmodule IncompleteErrors do
    @ns :test

    def ns, do: @ns

    def domain(module, code, detail), do: domain(module, code, detail, nil)

    def domain(module, :not_found = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Запись не найдена",
        detail: detail
      )
    end

    def domain(module, :version_mismatch = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Версия записи не совпадает с ожидаемой",
        detail: detail
      )
    end

    def domain(module, :incomplete_result = code, detail, message) do
      Error.domain(module,
        code: code,
        ns: ns(),
        message: message || "Не удалось получить все запрошенные записи",
        detail: detail
      )
    end
  end

  def always_true(_context), do: true

  defmodule WriteSchema do
    use Ecto.Schema

    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: false}

    schema "fake_writes" do
      field :name, :string
    end

    def changeset(schema, attrs), do: cast(schema, attrs, ~w(id name)a)
  end

  defmodule VersionedSchema do
    use Ecto.Schema

    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: false}

    schema "fake_versioned" do
      field :name, :string
      field :version, :integer
    end

    def changeset(schema, attrs), do: cast(schema, attrs, ~w(id name version)a)
  end

  defmodule VersionedDao do
    def one(_query, _opts), do: %VersionedSchema{id: "1", name: "старое", version: 3}

    def delete_all(query, _opts) do
      send(self(), {:delete_query, query})
      {0, nil}
    end

    def update(changeset, _opts) do
      send(self(), {:update_filters, changeset.filters})
      raise Ecto.StaleEntryError, action: :update, changeset: changeset
    end
  end

  defmodule ManyDao do
    def all(_query, _opts), do: [%VersionedSchema{id: "1", name: "старое", version: 3}]
  end

  defmodule StubDao do
    def insert(changeset, _opts), do: {:ok, Ecto.Changeset.apply_changes(changeset)}

    def exists?(_query, _opts), do: false

    def one(_query, _opts), do: %WriteSchema{id: "1", name: "старое"}

    def update(changeset, _opts), do: {:ok, Ecto.Changeset.apply_changes(changeset)}
  end

  defmodule OverridingInsert do
    @moduledoc false

    def insert(_entity, _context, _opts), do: raise("модульный insert не должен вызываться")

    def update(_entity, _context, _opts), do: raise("модульный update не должен вызываться")
  end

  defmodule FailingDao do
    def insert(changeset, _opts), do: {:error, %{changeset | errors: failure(), valid?: false}}

    def one(_query, _opts), do: %WriteSchema{id: "1", name: "старое"}

    def update(changeset, _opts), do: {:error, %{changeset | errors: failure(), valid?: false}}

    defp failure do
      [
        {:name,
         {"should be at least %{count} character(s)", [count: 3, validation: :length, kind: :min, type: :string]}}
      ]
    end
  end

  defmodule WriteEntity do
    defstruct [:id, :name]
  end

  defmodule SampleView do
    use Core.View,
      fields: [
        id: [type: :string],
        name: [type: :string],
        version: [type: :pos_integer]
      ]
  end

  def to_view(%VersionedSchema{} = row) do
    %SampleView{id: row.id, name: row.name, version: row.version}
  end

  defmodule ViewReadRepo do
    use Core.Repo,
      only: :read,
      view: Core.Repo.PgTest.SampleView
  end

  defmodule ViewReadRepoPg do
    use Core.Repo.Pg,
      behaviour: Core.Repo.PgTest.ViewReadRepo,
      repo: Core.Repo.PgTest.VersionedDao,
      schema: Core.Repo.PgTest.VersionedSchema,
      to_view: &Core.Repo.PgTest.to_view/1,
      default_filters: &Core.Repo.PgTest.always_true/1,
      errors: Core.Repo.PgTest.Errors
  end

  defp write_pg(to_entity) do
    %Config{
      dao: StubDao,
      module: __MODULE__,
      schema: WriteSchema,
      query: WriteSchema,
      default_filters: &__MODULE__.always_true/1,
      to_entity: to_entity,
      to_model: &Function.identity/1,
      to_id: &Function.identity/1,
      version_field: :version,
      shadow_copy?: false,
      errors: Errors,
      constraint_errors: %{}
    }
  end

  defp shadow_pg do
    %{write_pg(raising_to_entity()) | shadow_copy?: true, to_model: &Map.from_struct/1}
  end

  defp raising_to_entity, do: fn _row -> raise "to_entity не должен вызываться" end

  test "read-репозиторий с to_view декодирует строку в представление" do
    context = Context.new()

    assert {:ok, %SampleView{id: "1", name: "старое", version: 3}} =
             ViewReadRepoPg.get(%FakeId{value: "1"}, :current, context)

    assert {:ok, %SampleView{version: 3}} =
             ViewReadRepoPg.get(%FakeId{value: "1"}, Version.new!(3), context)

    assert {:error, %Error{code: :version_mismatch}} =
             ViewReadRepoPg.get(%FakeId{value: "1"}, Version.new!(2), context)
  end

  test "read-репозиторий с to_view не получает методов записи" do
    refute Core.Helper.Module.exports?(ViewReadRepoPg, :insert, 3)
    refute Core.Helper.Module.exports?(ViewReadRepoPg, :save, 3)
    refute Core.Helper.Module.exports?(ViewReadRepoPg, :delete, 4)
    assert Core.Helper.Module.exports?(ViewReadRepoPg, :page, 4)
  end

  test "to_model обязателен только для behaviour с записью" do
    assert_raise CompileError,
                 ~r/to_model: обязателен для behaviour с insert\/update\/save/,
                 fn ->
                   Code.eval_quoted(
                     quote do
                       defmodule Core.Repo.PgTest.NoModelBehaviour do
                         use Core.Repo,
                           only: [:get, :insert, :update, :save]
                       end

                       defmodule Core.Repo.PgTest.NoModel do
                         use Core.Repo.Pg,
                           behaviour: Core.Repo.PgTest.NoModelBehaviour,
                           schema: Core.Repo.PgTest.FakeSchema,
                           to_entity: &Function.identity/1,
                           default_filters: &Core.Repo.PgTest.always_true/1,
                           errors: Core.Repo.PgTest.Errors
                       end
                     end
                   )
                 end
  end

  test "to_view недопустим для behaviour с записью" do
    assert_raise CompileError, ~r/to_view: недопустим для behaviour с insert\/update\/save/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.ViewWriteBehaviour do
            use Core.Repo,
              only: [:get, :insert, :update, :save]
          end

          defmodule Core.Repo.PgTest.ViewWrite do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.ViewWriteBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_view: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "shadow_copy? недопустим с to_view" do
    assert_raise CompileError, ~r/shadow_copy\?: недопустим с to_view:/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.ViewShadowBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.ViewShadow do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.ViewShadowBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_view: &Function.identity/1,
              shadow_copy?: true,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "to_entity и to_view взаимоисключающие" do
    assert_raise CompileError, ~r/to_entity\/to_view: взаимоисключающие/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.BothMappersBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.BothMappers do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.BothMappersBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_view: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "требует хотя бы один декодер строки" do
    assert_raise CompileError, ~r/нужен декодер строки/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.NoMapperBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.NoMapper do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.NoMapperBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "требует опцию behaviour" do
    assert_raise CompileError, ~r/нет обязательных опций: \[:behaviour\]/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.MissingBehaviour do
            use Core.Repo.Pg,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "отклоняет недопустимый shadow_copy?" do
    assert_raise CompileError, ~r/^Repo\.Pg: shadow_copy\?: ожидается boolean, получено :maybe$/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.ShadowBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.BadShadow do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.ShadowBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              shadow_copy?: :maybe,
              errors: Core.Repo.PgTest.Errors
          end
        end
      )
    end
  end

  test "несобранный модуль errors: — CompileError" do
    assert_raise CompileError, ~r/^Repo\.Pg: errors: модуль Core\.Repo\.PgTest\.NoSuchErrors недоступен/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.NoSuchErrorsBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.NoSuchErrorsRepo do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.NoSuchErrorsBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.NoSuchErrors
          end
        end
      )
    end
  end

  test "отклоняет keyword вместо модуля Errors" do
    assert_raise CompileError, ~r/^Repo\.Pg: errors: ожидается модуль, получено \[not_found: "Запись не найдена"/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.KeywordErrorsBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.KeywordErrors do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.KeywordErrorsBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: [
                not_found: "Запись не найдена",
                version_mismatch: "Версия записи не совпадает с ожидаемой",
                incomplete_result: "Не удалось получить все запрошенные записи",
                no_ids: "Список идентификаторов не может быть пустым"
              ]
          end
        end
      )
    end
  end

  test "требует clause для всех repo-кодов" do
    assert_raise CompileError, ~r/отсутствует clause для :no_ids/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.MissingErrorsBehaviour do
            use Core.Repo,
              only: :read
          end

          defmodule Core.Repo.PgTest.MissingErrors do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.MissingErrorsBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.IncompleteErrors
          end
        end
      )
    end
  end

  # foreign_key: нормализуется в :foreign — именно этот error_type Ecto кладёт в ошибку
  # changeset (Ecto.Changeset.foreign_key_constraint/3), и по нему идёт сверка.
  test "нормализует constraint_errors" do
    assert %{
             {:unique, :name} => :already_exists,
             {:foreign, :created_by_id} => :invalid_ref
           } ==
             Core.Repo.Pg.normalize_constraint_errors!(
               unique: [name: :already_exists],
               foreign_key: [created_by_id: :invalid_ref]
             )
  end

  test "отклоняет неизвестный тип constraint_errors" do
    assert_raise CompileError, ~r/неизвестный тип :weird/, fn ->
      Core.Repo.Pg.normalize_constraint_errors!(weird: [name: :already_exists])
    end
  end

  test "отклоняет дубликат поля в constraint_errors" do
    assert_raise CompileError, ~r/дубликат \{:unique, :name\}/, fn ->
      Core.Repo.Pg.normalize_constraint_errors!(unique: [name: :already_exists, name: :other])
    end
  end

  test "требует clause для кодов constraint_errors" do
    assert_raise CompileError,
                 ~r/constraint_errors: отсутствует clause для :already_exists/,
                 fn ->
                   Code.eval_quoted(
                     quote do
                       defmodule Core.Repo.PgTest.MissingConstraintBehaviour do
                         use Core.Repo,
                           only: :read
                       end

                       defmodule Core.Repo.PgTest.MissingConstraint do
                         use Core.Repo.Pg,
                           behaviour: Core.Repo.PgTest.MissingConstraintBehaviour,
                           schema: Core.Repo.PgTest.FakeSchema,
                           to_entity: &Function.identity/1,
                           to_model: &Function.identity/1,
                           default_filters: &Core.Repo.PgTest.always_true/1,
                           errors: Core.Repo.PgTest.Errors,
                           constraint_errors: [
                             unique: [name: :already_exists]
                           ]
                       end
                     end
                   )
                 end
  end

  test "незамапленный провал записи становится прикладной ошибкой, а не changeset'ом" do
    pg = %{write_pg(raising_to_entity()) | dao: FailingDao}
    entity = %{id: "1", name: "но"}

    assert {:error, %Error{kind: :app, ns: :repo, code: :write_failed} = error} =
             Core.Repo.Pg.insert(pg, entity, Context.new())

    assert error.detail.schema == WriteSchema
    assert error.detail.errors == %{name: ["should be at least 3 character(s)"]}

    assert {:error, %Error{kind: :app, code: :write_failed}} =
             Core.Repo.Pg.update(pg, entity, Context.new())
  end

  test "changeset_errors подставляет опции в шаблон сообщения" do
    changeset = %Ecto.Changeset{
      errors: [{:name, {"should be at least %{count} character(s)", [count: 3]}}],
      valid?: false
    }

    assert %{name: ["should be at least 3 character(s)"]} =
             Core.Repo.Pg.changeset_errors(changeset)
  end

  test "match_constraint_error находит unique по полю" do
    mapping = %{{:unique, :name} => :already_exists}

    changeset = %Ecto.Changeset{
      errors: [
        {:name, {"has already been taken", [constraint: :unique, constraint_name: "products_name_index"]}}
      ],
      valid?: false
    }

    assert {:ok, :already_exists, :name} ==
             Core.Repo.Pg.match_constraint_error(changeset, mapping)

    assert :error == Core.Repo.Pg.match_constraint_error(changeset, %{})
  end

  test "match_constraint_error находит foreign_key по полю" do
    mapping =
      Core.Repo.Pg.normalize_constraint_errors!(foreign_key: [delivery_id: :unknown_delivery])

    changeset = %Ecto.Changeset{
      errors: [
        {:delivery_id, {"does not exist", [constraint: :foreign, constraint_name: "acceptances_delivery_id_fkey"]}}
      ],
      valid?: false
    }

    assert {:ok, :unknown_delivery, :delivery_id} ==
             Core.Repo.Pg.match_constraint_error(changeset, mapping)
  end

  test "реализует behaviour и выводит only из callbacks" do
    {{behaviour, impl}, _} =
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.PartialBehaviour do
            use Core.Repo,
              only: [:get, :insert]
          end

          defmodule Core.Repo.PgTest.PartialImpl do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.PartialBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end

          {Core.Repo.PgTest.PartialBehaviour, Core.Repo.PgTest.PartialImpl}
        end
      )

    assert Core.Helper.Module.exports?(impl, :get, 3)
    assert Core.Helper.Module.exports?(impl, :get, 4)
    assert Core.Helper.Module.exports?(impl, :insert, 2)
    assert Core.Helper.Module.exports?(impl, :insert, 3)
    refute Core.Helper.Module.exports?(impl, :update, 2)
    refute Core.Helper.Module.exports?(impl, :update, 3)

    behaviours =
      impl.__info__(:attributes)
      |> Keyword.get_values(:behaviour)
      |> List.flatten()

    assert behaviour in behaviours
  end

  test "компилируется без опции default_filters" do
    {impl, _} =
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.DefaultFiltersBehaviour do
            use Core.Repo,
              only: [:count]
          end

          defmodule Core.Repo.PgTest.DefaultFiltersImpl do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.DefaultFiltersBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              errors: Core.Repo.PgTest.Errors
          end

          Core.Repo.PgTest.DefaultFiltersImpl
        end
      )

    assert Core.Helper.Module.exports?(impl, :count, 1)
    assert Core.Repo.Pg.always_true(Context.new())
  end

  test "guard по id отклоняет чужой struct" do
    {impl, _} =
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.IdBehaviour do
            use Core.Repo,
              only: [:get]
          end

          defmodule Core.Repo.PgTest.IdImpl do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.IdBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              id: Core.Repo.PgTest.FakeId,
              errors: Core.Repo.PgTest.Errors
          end

          Core.Repo.PgTest.IdImpl
        end
      )

    assert_raise FunctionClauseError, fn ->
      impl.get(
        %Core.Repo.PgTest.OtherId{value: 1},
        :current,
        Context.new()
      )
    end
  end

  test "без опции id любой id проходит guard" do
    {impl, _} =
      Code.eval_quoted(
        quote do
          defmodule Core.Repo.PgTest.NoIdBehaviour do
            use Core.Repo,
              only: [:get]
          end

          defmodule Core.Repo.PgTest.NoIdImpl do
            use Core.Repo.Pg,
              behaviour: Core.Repo.PgTest.NoIdBehaviour,
              schema: Core.Repo.PgTest.FakeSchema,
              to_entity: &Function.identity/1,
              to_model: &Function.identity/1,
              default_filters: &Core.Repo.PgTest.always_true/1,
              errors: Core.Repo.PgTest.Errors
          end

          Core.Repo.PgTest.NoIdImpl
        end
      )

    try do
      impl.get(:any_id, :current, Context.new())
    rescue
      FunctionClauseError ->
        flunk("guard должен принимать произвольный id, если опция id не задана")

      _other ->
        :ok
    end
  end

  test "insert возвращает входной агрегат и не декодирует строку обратно в domain" do
    pg = write_pg(raising_to_entity())
    entity = %{id: "1", name: "новое"}

    assert {:ok, ^entity} = Core.Repo.Pg.insert(pg, entity, Context.new())
  end

  test "update возвращает входной агрегат и не декодирует строку обратно в domain" do
    pg = write_pg(raising_to_entity())
    entity = %{id: "1", name: "новое"}

    assert {:ok, ^entity} = Core.Repo.Pg.update(pg, entity, Context.new())
  end

  test "save/4 вне макроса выбирает generic insert/update, а не методы модуля реализации" do
    pg = %{write_pg(raising_to_entity()) | module: OverridingInsert}
    entity = %{id: "1", name: "новое"}

    assert {:ok, ^entity} = Core.Repo.Pg.save(pg, entity, Context.new())
  end

  test "insert кладёт входной агрегат эталоном в Repo.Sc" do
    pg = shadow_pg()
    context = Core.Repo.Sc.init(Context.new())
    entity = %WriteEntity{id: "1", name: "новое"}

    assert {:ok, ^entity} = Core.Repo.Pg.insert(pg, entity, context)
    assert Core.Repo.Sc.find(context, WriteEntity, "1") == entity
  end

  test "update кладёт входной агрегат эталоном в Repo.Sc" do
    pg = shadow_pg()
    context = Core.Repo.Sc.init(Context.new())
    entity = %WriteEntity{id: "1", name: "новое"}

    assert {:ok, ^entity} = Core.Repo.Pg.update(pg, entity, context)
    assert Core.Repo.Sc.find(context, WriteEntity, "1") == entity
  end

  describe "конкурентная запись" do
    test "delete с %Version{} фильтрует по версии в самом DELETE" do
      pg = versioned_pg()
      version = Version.new!(3)

      assert {:error, %Error{code: :version_mismatch} = error} =
               Core.Repo.Pg.delete(pg, "1", version, Context.new())

      assert error.detail == %{id: "1", expected: version, actual: :stale, source: :expected}
      assert_received {:delete_query, query}
      assert inspect(query) =~ ".version =="
    end

    test "delete с :current не добавляет предикат и отдаёт not_found" do
      pg = versioned_pg()

      assert {:error, %Error{code: :not_found}} =
               Core.Repo.Pg.delete(pg, "1", :current, Context.new())

      assert_received {:delete_query, query}
      refute inspect(query) =~ ".version =="
    end

    test "update фильтрует по прочитанной версии и мапит stale в version_mismatch" do
      pg = versioned_pg()
      entity = %{id: "1", name: "новое", version: 4}

      assert {:error, %Error{code: :version_mismatch} = error} =
               Core.Repo.Pg.update(pg, entity, Context.new())

      assert error.detail == %{id: "1", expected: 4, actual: :stale, source: :expected}
      assert_received {:update_filters, %{version: 3}}
    end

    test "список detail пачки — source: :expected у каждой пары" do
      pg = %{versioned_pg() | dao: ManyDao}
      version = Version.new!(2)

      assert {:error, %Error{code: :version_mismatch} = error} =
               Core.Repo.Pg.exists_all?(pg, [{"1", version}], Context.new())

      assert error.detail == [%{id: "1", expected: version, actual: 3, source: :expected}]
    end

    test "сверка версии строки — source: :expected, отличимый от отказа хранилища" do
      version = Version.new!(2)

      assert {:error, %Error{code: :version_mismatch} = error} =
               ViewReadRepoPg.get(%FakeId{value: "1"}, version, Context.new())

      assert error.detail == %{
               id: %FakeId{value: "1"},
               expected: version,
               actual: 3,
               source: :expected
             }
    end
  end

  describe "опции use" do
    test "save без insert/update в only: — отказ сборки" do
      message =
        ~r/^Repo\.Pg: only: save выбирает между insert и update — вместе с save нужны \[:insert, :update\]$/

      assert_raise CompileError, message, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Repo.PgTest.SaveOnlyBehaviour do
              use Core.Repo,
                only: [:get, :save]
            end

            defmodule Core.Repo.PgTest.SaveOnly do
              use Core.Repo.Pg,
                behaviour: Core.Repo.PgTest.SaveOnlyBehaviour,
                schema: Core.Repo.PgTest.FakeSchema,
                to_entity: &Function.identity/1,
                to_model: &Function.identity/1,
                default_filters: &Core.Repo.PgTest.always_true/1,
                errors: Core.Repo.PgTest.Errors
            end
          end
        )
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Repo\.Pg: неизвестные опции: \[:shadow_copy\]$/, fn ->
        expand_using(view_opts(shadow_copy: true))
      end
    end

    test "атрибут в errors: — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Repo\.Pg: errors: ожидается литерал, получено @errors$/, fn ->
        Code.compile_quoted(
          quote do
            defmodule Core.Repo.PgTest.AttrErrors do
              @errors Core.Repo.PgTest.Errors
              use Core.Repo.Pg,
                  unquote(view_opts(errors: quote(do: @errors)))
            end
          end
        )
      end
    end

    test "to_view: — выражение, проверяется в теле, с меткой" do
      assert {:__block__, _, _} = expand_using(view_opts(to_view: quote(do: @mapper)))

      assert_raise CompileError, ~r/^Repo\.Pg: to_view: ожидается захват функции арности 1 .*, получено 1$/, fn ->
        Code.compile_quoted(
          quote do
            defmodule Core.Repo.PgTest.IntMapper do
              @mapper 1
              use Core.Repo.Pg,
                  unquote(view_opts(to_view: quote(do: @mapper)))
            end
          end
        )
      end
    end

    test "query: — выражение, проверяется в теле, с меткой" do
      assert_raise CompileError, ~r/^Repo\.Pg: query: ожидается Ecto-запрос или схема, получено 1$/, fn ->
        Code.compile_quoted(
          quote do
            defmodule Core.Repo.PgTest.IntQuery do
              @query 1
              use Core.Repo.Pg,
                  unquote(view_opts(query: quote(do: @query)))
            end
          end
        )
      end
    end

    test "query: from(…) — выражение" do
      query = quote(do: from(s in Core.Repo.PgTest.VersionedSchema, where: s.version > 0))

      assert {{:module, impl, _binary, _}, []} =
               Code.eval_quoted(
                 quote do
                   defmodule Core.Repo.PgTest.FromQuery do
                     import Ecto.Query, only: [from: 2]

                     use Core.Repo.Pg,
                         unquote(view_opts(query: query))
                   end
                 end
               )

      assert Core.Helper.Module.exports?(impl, :page, 4)
    end
  end

  # ---

  defp view_opts(overrides) do
    Keyword.merge(
      [
        behaviour: ViewReadRepo,
        schema: VersionedSchema,
        to_view: quote(do: &Core.Repo.PgTest.to_view/1),
        errors: Errors
      ],
      overrides
    )
  end

  defp expand_using(opts) do
    {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Repo.Pg)
    Macro.expand(quote(do: Core.Repo.Pg.__using__(unquote(opts))), env)
  end

  defp versioned_pg do
    %Config{
      dao: VersionedDao,
      module: __MODULE__,
      schema: VersionedSchema,
      query: VersionedSchema,
      default_filters: &__MODULE__.always_true/1,
      to_entity: &%{decoded: &1.name},
      to_model: &Function.identity/1,
      to_id: &Function.identity/1,
      version_field: :version,
      shadow_copy?: false,
      errors: Errors,
      constraint_errors: %{}
    }
  end
end
