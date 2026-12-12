defmodule Core.Prim.UUIDTest do
  use ExUnit.Case,
    async: true

  alias Core.CodecFixture.Prim.External

  defmodule Id do
    use Core.Prim.UUID,
      name: "Идентификатор",
      version: 4
  end

  defmodule IdV1 do
    use Core.Prim.UUID,
      name: "ID v1",
      version: 1
  end

  defmodule IdV7 do
    use Core.Prim.UUID,
      name: "ID v7",
      version: 7
  end

  defmodule AnyVersion do
    use Core.Prim.UUID,
      name: "ID",
      version: nil
  end

  defmodule IdV7NoCheck do
    use Core.Prim.UUID,
      name: "ID v7",
      version: 7,
      check_version: false
  end

  defmodule Ref do
    use Core.Prim.UUID,
      name: "Ссылка",
      kind: :ref
  end

  defmodule StreamID do
    def namespace, do: "1b0f8f5e-8a54-4a7c-9a2b-3f6d2c8e5a11"
  end

  defmodule DeliveryID do
    use Core.Prim.UUID,
      name: "Поставка",
      version: 5,
      namespace: StreamID.namespace(),
      scope: "delivery"

    def from_number(number), do: from_key(number)

    def from_parts(parts), do: from_key(parts)
  end

  defmodule DeliveryXID do
    use Core.Prim.UUID,
      name: "Поставка x",
      version: 5,
      namespace: StreamID.namespace(),
      scope: "delivery:x"

    def from_number(number), do: from_key(number)
  end

  defmodule ItemInspectionID do
    use Core.Prim.UUID,
      name: "Проверка позиции",
      version: 5,
      namespace: StreamID.namespace(),
      scope: "item_inspection"

    def from_item(delivery_id, item_id), do: from_key([delivery_id, item_id])
  end

  defmodule DeliveryIDNoCheck do
    use Core.Prim.UUID,
      name: "Поставка",
      version: 5,
      check_version: false,
      namespace: StreamID.namespace(),
      scope: "delivery"

    def from_number(number), do: from_key(number)
  end

  defmodule SourceID do
    use Core.Prim.UUID,
      name: "Источник",
      version: :external
  end

  @uuid4 "550e8400-e29b-41d4-a716-446655440000"
  @uuid1 "6ba7b810-9dad-11d1-80b4-00c04fd430c8"

  test "casts valid uuid string" do
    assert {:ok, %Id{value: @uuid4}} = Id.new(@uuid4)
  end

  test "rejects invalid cast" do
    assert {:error,
            %Core.Error{
              kind: :domain,
              message: "Идентификатор: невалидное значение"
            }} = Id.new("not-a-uuid")
  end

  test "validates version" do
    assert {:error, %Core.Error{kind: :domain, code: :version}} = Id.new(@uuid1)
    assert {:ok, %AnyVersion{}} = AnyVersion.new(@uuid1)
  end

  test "check_version: false skips version validation on construct" do
    assert {:ok, %IdV7NoCheck{}} = IdV7NoCheck.new(@uuid4)
    assert {:ok, %IdV7NoCheck{}} = IdV7NoCheck.new(@uuid1)
  end

  test "check_version: false still generates configured version" do
    id = IdV7NoCheck.new()
    assert {:ok, info} = UUID.info(IdV7NoCheck.value(id))
    assert Keyword.get(info, :version) == 7
  end

  test "new!/1 and value/1" do
    assert @uuid4 = Id.value(Id.new!(@uuid4))
  end

  test "new/0 generates uuid v4" do
    id = Id.new()
    assert %Id{} = id
    assert {:ok, info} = UUID.info(Id.value(id))
    assert Keyword.get(info, :version) == 4
  end

  test "new/0 generates uuid v1" do
    id = IdV1.new()
    assert {:ok, info} = UUID.info(IdV1.value(id))
    assert Keyword.get(info, :version) == 1
  end

  test "new/0 generates uuid v7" do
    id = IdV7.new()
    assert {:ok, info} = UUID.info(IdV7.value(id))
    assert Keyword.get(info, :version) == 7
  end

  test "new/0 v7 строго возрастает: 10 000 значений монотонны и уникальны" do
    values = for _ <- 1..10_000, do: IdV7.value(IdV7.new())

    assert Enum.all?(Enum.zip(values, tl(values)), fn {prev, next} -> prev < next end)
    assert length(Enum.uniq(values)) == 10_000
  end

  test "custom kind сохраняется" do
    assert Ref.__domain_kind__() == :ref
    assert {:ok, %Ref{value: @uuid4}} = Ref.new(@uuid4)
  end

  test "rejects unsupported version at compile time" do
    assert_raise CompileError, ~r/version: ожидается одно из/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Prim.UUIDTest.IdV3 do
            use Core.Prim.UUID,
              name: "ID v3",
              version: 3
          end
        end
      )
    end
  end

  test "rejects non-boolean check_version at compile time" do
    assert_raise CompileError, ~r/check_version: ожидается true или false/, fn ->
      Code.eval_quoted(
        quote do
          defmodule Core.Prim.UUIDTest.BadCheck do
            use Core.Prim.UUID,
              name: "ID",
              check_version: "нет"
          end
        end
      )
    end
  end

  test "new/0 with version nil generates v4" do
    id = AnyVersion.new()
    assert {:ok, info} = UUID.info(AnyVersion.value(id))
    assert Keyword.get(info, :version) == 4
  end

  test "format/2 full hex urn" do
    id = Id.new!(@uuid4)

    assert Id.format(id, :full) == @uuid4
    assert Id.format(id, :hex) == "550e8400e29b41d4a716446655440000"
    assert Id.format(id, :urn) == "urn:uuid:550e8400-e29b-41d4-a716-446655440000"
  end

  test "round-trip via hex and urn" do
    id = Id.new()
    assert {:ok, from_hex} = Id.new(Id.format(id, :hex))
    assert {:ok, from_urn} = Id.new(Id.format(id, :urn))
    assert from_hex == id
    assert from_urn == id
  end

  describe "нормализация и формат" do
    test "все формы ввода дают одно каноническое значение" do
      canonical = Id.new!(@uuid4)

      assert Id.new!("550E8400-E29B-41D4-A716-446655440000") == canonical
      assert Id.new!("550e8400e29b41d4a716446655440000") == canonical
      assert Id.new!("550E8400E29B41D4A716446655440000") == canonical
      assert Id.new!("urn:uuid:550e8400-e29b-41d4-a716-446655440000") == canonical
      assert Id.new!("urn:uuid:550E8400-E29B-41D4-A716-446655440000") == canonical
    end

    test "format/2 не зависит от формы, в которой значение пришло" do
      for raw <- [
            @uuid4,
            "550E8400-E29B-41D4-A716-446655440000",
            "550e8400e29b41d4a716446655440000",
            "urn:uuid:550e8400-e29b-41d4-a716-446655440000"
          ] do
        id = Id.new!(raw)

        assert Id.format(id, :full) == @uuid4
        assert Id.format(id, :hex) == "550e8400e29b41d4a716446655440000"
        assert Id.format(id, :urn) == "urn:uuid:" <> @uuid4
      end
    end

    test "Prim.UUID.format/2 принимает и неканоническую строку" do
      for raw <- [
            "550E8400-E29B-41D4-A716-446655440000",
            "550e8400e29b41d4a716446655440000",
            "urn:uuid:550e8400-e29b-41d4-a716-446655440000"
          ] do
        assert Core.Prim.UUID.format(raw, :full) == @uuid4
        assert Core.Prim.UUID.format(raw, :hex) == "550e8400e29b41d4a716446655440000"
      end
    end

    test "cast отвергает строку канонической длины с не-hex символами" do
      assert {:error, {:invalid_uuid, _}} =
               Core.Prim.UUID.cast("550e8400-e29b-41d4-a716-44665544zzzz")

      assert {:error, {:invalid_uuid, _}} =
               Core.Prim.UUID.cast("550e8400+e29b+41d4+a716+446655440000")

      assert {:error, {:invalid_uuid, _}} = Core.Prim.UUID.cast("")
      assert {:error, {:invalid_uuid, _}} = Core.Prim.UUID.cast(@uuid4 <> "0")
      assert {:error, {:invalid_uuid, _}} = Core.Prim.UUID.cast(:not_a_binary)
    end

    test "cast сохраняет каноническое значение как есть" do
      assert {:ok, @uuid4} = Core.Prim.UUID.cast(@uuid4)
    end
  end

  describe "идентификатор из ключа (version: 5)" do
    test "from_key/1 считает вложенный UUIDv5: namespace → область ключа → части ключа" do
      assert DeliveryID.value(DeliveryID.from_number("DLV-1")) == "48729eb6-0c8a-5383-a0c4-e8b281bbda54"

      assert ItemInspectionID.value(
               ItemInspectionID.from_item(
                 "0190a0c0-0000-7000-8000-000000000001",
                 "0190a0c0-0000-7000-8000-000000000002"
               )
             ) == "c710c79e-cc22-5467-91c7-fd8cc95b5832"
    end

    test "from_key/1: строка — ключ из одной части" do
      assert %DeliveryID{} = id = DeliveryID.from_number("x")
      assert DeliveryID.from_parts(["x"]) == id
    end

    test "from_key/1: граница области и ключа не склеивается" do
      refute DeliveryID.value(DeliveryID.from_number("x:y")) ==
               DeliveryXID.value(DeliveryXID.from_number("y"))

      refute DeliveryID.from_parts(["x", "y"]) == DeliveryID.from_number("x:y")
    end

    test "new/1 проверяет версию 5, check_version: false её снимает" do
      assert {:ok, %DeliveryID{}} = DeliveryID.new("48729eb6-0c8a-5383-a0c4-e8b281bbda54")
      assert {:error, %Core.Error{kind: :domain, code: :version}} = DeliveryID.new(@uuid4)
      assert {:ok, %DeliveryIDNoCheck{}} = DeliveryIDNoCheck.new(@uuid4)
    end

    test "new/0 не генерируется, from_key/1 приватен" do
      Code.ensure_loaded!(DeliveryID)

      refute Core.Helper.Module.exports?(DeliveryID, :new, 0)
      refute Core.Helper.Module.exports?(DeliveryID, :from_key, 1)
    end

    test "CompileError: нет namespace: или scope: при version: 5" do
      assert_raise CompileError, ~r/namespace: обязательна при version: 5/, fn ->
        compile_uuid(version: 5, scope: "delivery")
      end

      assert_raise CompileError, ~r/scope: обязательна при version: 5/, fn ->
        compile_uuid(version: 5, namespace: StreamID.namespace())
      end
    end

    test "CompileError: невалидный namespace: и пустой scope:" do
      assert_raise CompileError, ~r/namespace: ожидается UUID-строка, получено "delivery"/, fn ->
        compile_uuid(version: 5, namespace: "delivery", scope: "delivery")
      end

      assert_raise CompileError, ~r/namespace: ожидается UUID-строка, получено :dns/, fn ->
        compile_uuid(version: 5, namespace: :dns, scope: "delivery")
      end

      assert_raise CompileError, ~r/scope: ожидается непустая строка, получено ""/, fn ->
        compile_uuid(version: 5, namespace: StreamID.namespace(), scope: "")
      end
    end

    test "CompileError: namespace: и scope: при версии, отличной от 5" do
      assert_raise CompileError, ~r/namespace: допустима только при version: 5/, fn ->
        compile_uuid(version: 7, namespace: StreamID.namespace())
      end

      assert_raise CompileError, ~r/scope: допустима только при version: 5/, fn ->
        compile_uuid(scope: "delivery")
      end
    end
  end

  describe "внешний идентификатор (version: :external)" do
    test "new/0 и from_key/1 не генерируются" do
      Code.ensure_loaded!(SourceID)

      refute Core.Helper.Module.exports?(SourceID, :new, 0)
      refute Core.Helper.Module.exports?(SourceID, :from_key, 1)
    end

    test "new/1 принимает UUID любой версии и отвергает не-UUID" do
      for uuid <- [@uuid1, @uuid4, "48729eb6-0c8a-5383-a0c4-e8b281bbda54", "0190a0c0-0000-7000-8000-000000000001"] do
        assert {:ok, %SourceID{value: ^uuid}} = SourceID.new(uuid)
      end

      assert {:error, %Core.Error{kind: :domain}} = SourceID.new("not-a-uuid")
    end

    test "вызов new/0 — предупреждение сборки" do
      {_result, diagnostics} =
        Code.with_diagnostics(fn ->
          Code.compile_quoted(
            quote do
              defmodule Core.Prim.UUIDTest.SourceCaller do
                def id, do: Core.Prim.UUIDTest.SourceID.new()
              end
            end
          )
        end)

      assert Enum.any?(diagnostics, &(&1.severity == :warning and &1.message =~ "new/0 is undefined"))
    end

    test "round-trip через профиль кодека" do
      id = SourceID.new!(@uuid1)

      assert {:ok, ^id} = External.load(SourceID, External.dump(id))
    end

    test "CompileError: check_version:, namespace: и scope: при version: :external" do
      assert_raise CompileError, ~r/check_version: допустима только при version: 1 \/ 4 \/ 5 \/ 7/, fn ->
        compile_uuid(version: :external, check_version: false)
      end

      assert_raise CompileError, ~r/namespace: допустима только при version: 5/, fn ->
        compile_uuid(version: :external, namespace: StreamID.namespace())
      end

      assert_raise CompileError, ~r/scope: допустима только при version: 5/, fn ->
        compile_uuid(version: :external, scope: "source")
      end
    end
  end

  test "generate/0 — UUID v4 без аргумента" do
    uuid = Core.Prim.UUID.generate()

    assert String.length(uuid) == 36
    assert <<_::binary-14, "4", _::binary>> = uuid
  end

  defp compile_uuid(opts) do
    Code.eval_quoted(
      quote do
        defmodule Core.Prim.UUIDTest.KeyID do
          use Core.Prim.UUID,
              unquote([name: "ID"] ++ opts)
        end
      end
    )
  end
end
