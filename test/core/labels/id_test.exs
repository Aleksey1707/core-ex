defmodule Core.Labels.IDTest do
  use ExUnit.Case,
    async: true

  alias Core.Labels.ID
  alias Core.LabelsFixture.ItemID
  alias Core.LabelsFixture.ItemQuery
  alias Core.LabelsFixture.Name
  alias Core.LabelsFixture.SnapshotID
  alias Core.LabelsFixture.UserID
  alias Core.LabelsFixture.UserQuery

  test "find/1 — объявление вида id" do
    assert ID.find(ItemID) == %{kind: :ref, entity: :stock_item, resolver: ItemQuery}
    assert ID.find(UserID) == %{kind: :user, entity: nil, resolver: UserQuery}
    assert ID.find(SnapshotID) == %{kind: :id, entity: nil, resolver: nil}
  end

  test "find/1 — nil у Prim без объявления и у модуля без Prim" do
    assert ID.find(Name) == nil
    assert ID.find(URI) == nil
  end

  describe "отказ сборки" do
    test "kind: вне ~w(ref user id)a — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: kind: ожидается один из \[:ref, :user, :id\], получено :link$/, fn ->
        compile_id(:Other, kind: :link)
      end
    end

    test "без kind: — CompileError" do
      assert_raise CompileError, ~r/Labels.ID: нет обязательных опций: \[:kind\]/, fn ->
        compile_id(:NoKind, entity: :item)
      end
    end

    test ":ref без entity: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: `kind: :ref` без `entity:`/, fn ->
        compile_id(:NoEntity, kind: :ref, resolver: ItemQuery)
      end
    end

    test ":ref с entity: не атомом — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: entity: ожидается атом вида записи, получено "stockItem"$/, fn ->
        compile_id(:StringEntity, kind: :ref, entity: "stockItem", resolver: ItemQuery)
      end
    end

    test ":ref без resolver: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: вид id со ссылкой без `resolver:`/, fn ->
        compile_id(:NoResolver, kind: :ref, entity: :item)
      end
    end

    test ":user без resolver: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: вид id со ссылкой без `resolver:`/, fn ->
        compile_id(:UserNoResolver, kind: :user)
      end
    end

    test "resolver: не модулем — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: resolver: ожидается модуль, получено :names$/, fn ->
        compile_id(:AtomResolver, kind: :user, resolver: :names)
      end
    end

    test ":user с entity: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: entity: у `kind: :user` не задаётся$/, fn ->
        compile_id(:UserEntity, kind: :user, entity: :item, resolver: UserQuery)
      end
    end

    test ":id с resolver: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: resolver: у `kind: :id` не задаётся$/, fn ->
        compile_id(:IdResolver, kind: :id, resolver: ItemQuery)
      end
    end

    test ":id с entity: — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: entity: у `kind: :id` не задаётся$/, fn ->
        compile_id(:IdEntity, kind: :id, entity: :item)
      end
    end

    test "неизвестная опция — CompileError" do
      assert_raise CompileError, ~r/Labels.ID: неизвестные опции: \[:name\]/, fn ->
        compile_id(:Unknown, kind: :id, name: "Id")
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Labels.ID: неизвестные опции: \[:entiy\]$/, fn ->
        {:ok, env} = Macro.Env.define_require(__ENV__, [], ID)
        Macro.expand(quote(do: Core.Labels.ID.__using__(kind: :ref, entiy: :item)), env)
      end
    end

    test "атрибут в опции — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Labels.ID: entity: ожидается литерал, получено @entity$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.IDTest.AttrEntity do
              use Core.Prim.UUID,
                name: "Id",
                version: 7

              @entity :item
              use Core.Labels.ID,
                kind: :ref,
                entity: @entity,
                resolver: Core.LabelsFixture.ItemQuery
            end
          end
        )
      end
    end

    test "модуль без use Core.Prim — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: не Prim: `use Core.Labels.ID` подключается после/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.IDTest.NotPrim do
              use Core.Labels.ID,
                kind: :id
            end
          end
        )
      end
    end

    test "вместе с Core.Labels.Text — CompileError" do
      assert_raise CompileError, ~r/^Labels.ID: `use Core.Labels.ID` и `use Core.Labels.Text` вместе/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Labels.IDTest.WithText do
              use Core.Prim.UUID,
                name: "Id",
                version: 7

              use Core.Labels.Text,
                with: &Kernel.inspect/1

              use Core.Labels.ID,
                kind: :id
            end
          end
        )
      end
    end
  end

  describe "declared?/1" do
    test "Prim с use Core.Labels.ID, который ещё собирается, — да; Prim без него — нет" do
      defmodule DeclaredID do
        use Core.Prim.UUID,
          name: "Объявлен",
          version: 7

        use Core.Labels.ID,
          kind: :id

        @declared Core.Labels.ID.declared?(__MODULE__)

        def declared, do: @declared
      end

      defmodule UndeclaredID do
        use Core.Prim.UUID,
          name: "Не объявлен",
          version: 7

        @declared Core.Labels.ID.declared?(__MODULE__)

        def declared, do: @declared
      end

      assert DeclaredID.declared()
      refute UndeclaredID.declared()
    end
  end

  # ---

  defp compile_id(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Prim.UUID,
            name: "Id",
            version: 7

          use Core.Labels.ID,
              unquote(opts)
        end
      end
    )
  end
end
