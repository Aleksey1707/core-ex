defmodule Core.Codec.PluginFieldsTest do
  use ExUnit.Case,
    async: true

  alias Core.Error
  alias Core.Prim
  alias Core.PrimFixture
  alias Core.Version

  defmodule Name do
    use Prim.String,
      name: "Имя",
      min_len: 1,
      max_len: 50
  end

  defmodule ID do
    use Prim.UUID,
      name: "ID",
      version: 4
  end

  defmodule OwnerID do
    use Prim.Compose,
      name: "Владелец",
      of: ID
  end

  defmodule Slug do
    use Prim.String,
      name: "Код",
      max_len: 50,
      kind: :slug
  end

  defmodule Item do
    use Core.Struct,
      fields: [
        id: [prim: ID],
        name: [prim: Name, wire: "title"],
        owner_id: [prim: OwnerID],
        secret: [prim: PrimFixture.Password],
        version: [prim: Version],
        note: [prim: Name, optional: true]
      ]
  end

  defmodule Tag do
    use Core.Struct,
      fields: [name: [prim: Name]]
  end

  defmodule Status do
    use Core.Enum,
      name: "Статус",
      values: ~w(new done)a
  end

  defmodule Badge do
    use Core.Struct,
      fields: [
        name: [prim: Name, wire: "title"],
        note: [prim: Name, optional: true, default: nil],
        status: [enum: Status, default: :new],
        tags: [list: [prim: Name]]
      ]
  end

  defmodule Card do
    use Core.Struct,
      fields: [
        status: [enum: Status],
        prev_status: [enum: Status, optional: true, default: nil],
        tag: [entity: Tag],
        parent: [entity: Tag, optional: true],
        tags: [list: [entity: Tag]],
        statuses: [list: [enum: Status], optional: true, default: nil],
        grid: [list: [list: [prim: Name]]],
        count: [type: :non_neg_integer],
        meta: [type: :map, optional: true, default: nil],
        label: [prim: Name, default: Name.new!("без имени")],
        rank: [enum: Status, default: :new],
        flag: [type: :boolean, default: true]
      ]
  end

  defmodule Team do
    use Core.Struct,
      fields: [
        roles: [set: [prim: Name]],
        ranks: [set: [type: :integer], default: MapSet.new()],
        tags: [set: [entity: Tag]],
        statuses: [set: [enum: Status], optional: true, default: nil],
        levels: [set: [set: [prim: Name]]]
      ]
  end

  defmodule Stock do
    use Core.Struct,
      fields: [
        counts: [map: [key: [prim: Name], value: [type: :integer]]],
        titles: [map: [key: [enum: Status], value: [prim: Name]], optional: true, default: nil],
        tags: [map: [key: [prim: ID], value: [entity: Tag]], default: %{}],
        owners: [map: [key: [prim: OwnerID], value: [set: [prim: Name]]]],
        grid: [map: [key: [type: :string], value: [map: [key: [prim: Name], value: [list: [enum: Status]]]]]]
      ]
  end

  defmodule GuardedMap do
    use Core.Struct,
      fields: [data: [type: :map, personal: false]]
  end

  defmodule Mark do
    defstruct [:name, events: []]
  end

  defmodule Pack do
    use Core.Struct,
      fields: [marks: [set: [entity: Mark]]]
  end

  defmodule Slot do
    alias Core.StructFixture.Errors

    use Core.Struct,
      fields: [name: [prim: Name], from: [type: :integer], to: [type: :integer]],
      validate: true

    def validate(%__MODULE__{from: from, to: to}) when from <= to, do: :ok

    def validate(%__MODULE__{from: from, to: to}),
      do: {:error, Errors.domain(__MODULE__, :inverted, %{from: from, to: to})}
  end

  defmodule Ranged do
    use Core.Struct,
      fields: [interval: [entity: Core.StructFixture.Interval]]
  end

  defmodule Plugin do
    use Core.Codec.Plugin,
      types: [
        Item,
        Tag,
        Badge,
        Card,
        Team,
        Stock,
        GuardedMap,
        Mark,
        Pack,
        Slot,
        Core.StructFixture.Guarded,
        Ranged,
        Core.StructFixture.Interval,
        Core.StructFixture.Window,
        Core.StructFixture.BadReturn,
        Core.StructFixture.PersonalValidated
      ]

    @impl true
    def dump(%Mark{name: name}, codec), do: %{"name" => codec.dump(name)}

    @impl true
    def load(Mark, wire, codec) do
      with {:ok, name} <- codec.load(Name, field(wire, :name)),
           do: {:ok, %Mark{name: name}}
    end
  end

  defmodule Facade do
    use Core.Codec.Facade,
      prim: Core.CodecFixture.Prim.Internal,
      plugins: [Plugin]
  end

  defmodule Label do
    use Core.Struct,
      fields: [name: [prim: Name]]
  end

  defmodule Money do
    defstruct [:amount, :currency]
  end

  defmodule MixedPlugin do
    use Core.Codec.Plugin,
      types: [Money, Label]

    @impl true
    def dump(%Money{amount: amount, currency: currency}, _codec), do: "#{amount} #{currency}"

    @impl true
    def load(Money, wire, _codec) when is_binary(wire) do
      [amount, currency] = String.split(wire, " ")
      {:ok, %Money{amount: String.to_integer(amount), currency: currency}}
    end
  end

  defmodule DumpOnlyPlugin do
    use Core.Codec.Plugin,
      types: [Label],
      loadable: false
  end

  defmodule DumpOnlyValidatedPlugin do
    use Core.Codec.Plugin,
      types: [Slot],
      loadable: false
  end

  defmodule Shape do
    defmodule Circle do
      use Core.Struct,
        fields: [kind: [type: :string], radius: [type: :pos_integer]]
    end

    defmodule Square do
      use Core.Struct,
        fields: [kind: [type: :string], side: [type: :pos_integer]]
    end
  end

  defmodule UnionPlugin do
    require Error

    use Core.Codec.Plugin,
      types: [Shape.Circle, Shape.Square],
      union: Shape

    @impl true
    def load(Shape, wire, codec) when is_map(wire) do
      case field(wire, :kind) do
        "circle" -> load(Shape.Circle, wire, codec)
        "square" -> load(Shape.Square, wire, codec)
        _other -> {:error, Error.domain(Shape, code: :invalid_value, ns: :codec, message: "неизвестная фигура")}
      end
    end
  end

  defmodule MixedFacade do
    use Core.Codec.Facade,
      prim: Core.CodecFixture.Prim.Internal,
      plugins: [MixedPlugin, UnionPlugin]
  end

  defmodule DumpOnlyFacade do
    use Core.Codec.Facade,
      prim: Core.CodecFixture.Prim.Internal,
      plugins: [DumpOnlyPlugin]
  end

  setup do
    item = %Item{
      id: ID.new!("6f1f8b8e-6b5a-4c47-9d5e-0b7c1d0e8f11"),
      name: Name.new!("Стол"),
      owner_id: OwnerID.new!("1d2c3b4a-5e6f-4a7b-8c9d-0e1f2a3b4c5d"),
      secret: PrimFixture.Password.new!("secret-password"),
      version: Version.new!(3),
      note: nil
    }

    %{item: item}
  end

  test "dump даёт wire-map по полям, ключ — wire: или имя поля", %{item: item} do
    assert Facade.dump(item) == %{
             "id" => "6f1f8b8e-6b5a-4c47-9d5e-0b7c1d0e8f11",
             "title" => "Стол",
             "owner_id" => "1d2c3b4a-5e6f-4a7b-8c9d-0e1f2a3b4c5d",
             "secret" => "secret-password",
             "version" => 3,
             "note" => nil
           }
  end

  test "round-trip через фасад", %{item: item} do
    assert Facade.load(Item, Facade.dump(item)) == {:ok, item}

    item = %{item | note: Name.new!("у окна")}
    assert Facade.load(Item, Facade.dump(item)) == {:ok, item}
    assert Facade.load(Tag, Facade.dump(%Tag{name: Name.new!("x")})) == {:ok, %Tag{name: Name.new!("x")}}
  end

  test "структура по полям: wire: и default: плагина не расходятся с её полями" do
    badge = %Badge{name: Name.new!("Стол"), note: nil, status: :done, tags: [Name.new!("x")]}

    assert Facade.dump(badge) == %{"title" => "Стол", "note" => nil, "status" => :done, "tags" => ["x"]}
    assert Facade.load(Badge, Facade.dump(badge)) == {:ok, badge}
    assert Facade.load(Badge, %{"title" => "Стол", "tags" => []}) == {:ok, %{badge | status: :new, tags: []}}
  end

  test "optional: отсутствующий ключ — nil", %{item: item} do
    wire = Map.delete(Facade.dump(item), "note")

    assert {:ok, %Item{note: nil}} = Facade.load(Item, wire)
  end

  test "чтение по wire: и атомарным ключам, лишние ключи игнорируются", %{item: item} do
    wire =
      item
      |> Facade.dump()
      |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)
      |> Map.put(:unknown, "x")

    assert Facade.load(Item, wire) == {:ok, item}
  end

  test "первая ошибка поля — итог", %{item: item} do
    wire = %{Facade.dump(item) | "id" => "not-uuid", "title" => ""}

    assert {:error, %Error{module: ID}} = Facade.load(Item, wire)
  end

  test "обязательное поле без ключа — ошибка его Prim", %{item: item} do
    wire = Map.delete(Facade.dump(item), "title")

    assert {:error, %Error{module: Name}} = Facade.load(Item, wire)
  end

  test "значение не того Prim — FunctionClauseError", %{item: item} do
    assert_raise FunctionClauseError, fn -> Facade.dump(%{item | name: "Стол"}) end
    assert_raise FunctionClauseError, fn -> Facade.dump(%{item | note: "у окна"}) end
  end

  describe "виды поля" do
    setup do
      card = %Card{
        status: :done,
        prev_status: nil,
        tag: %Tag{name: Name.new!("a")},
        parent: %Tag{name: Name.new!("p")},
        tags: [%Tag{name: Name.new!("b")}, %Tag{name: Name.new!("c")}],
        statuses: [:new, :done],
        grid: [[Name.new!("x")], []],
        count: 2,
        meta: %{"k" => 1},
        label: Name.new!("метка"),
        rank: :done,
        flag: false
      }

      %{card: card}
    end

    test "dump: enum и type — как есть, entity и list — через фасад", %{card: card} do
      assert Facade.dump(card) == %{
               "status" => :done,
               "prev_status" => nil,
               "tag" => %{"name" => "a"},
               "parent" => %{"name" => "p"},
               "tags" => [%{"name" => "b"}, %{"name" => "c"}],
               "statuses" => [:new, :done],
               "grid" => [["x"], []],
               "count" => 2,
               "meta" => %{"k" => 1},
               "label" => "метка",
               "rank" => :done,
               "flag" => false
             }
    end

    test "round-trip через фасад, enum из строки — cast", %{card: card} do
      assert Facade.load(Card, Facade.dump(card)) == {:ok, card}

      wire = %{Facade.dump(card) | "status" => "done", "statuses" => ["new", "done"]}
      assert Facade.load(Card, wire) == {:ok, card}

      card = %{card | parent: nil, statuses: nil, meta: nil}
      assert Facade.load(Card, Facade.dump(card)) == {:ok, card}
    end

    test "optional: отсутствующий ключ — nil", %{card: card} do
      wire = Map.drop(Facade.dump(card), ~w(prev_status parent statuses meta))

      assert {:ok, %Card{prev_status: nil, parent: nil, statuses: nil, meta: nil}} = Facade.load(Card, wire)
    end

    test "отказ cast enum — ошибка загрузки", %{card: card} do
      assert {:error, %Error{module: Status, code: :invalid_value}} =
               Facade.load(Card, %{Facade.dump(card) | "status" => "lost"})

      assert {:error, %Error{module: Card, detail: %{field: :statuses, index: 0}, parent: %Error{module: Status}}} =
               Facade.load(Card, %{Facade.dump(card) | "statuses" => ["lost"]})
    end

    test "ошибка элемента list: — ошибка поля с индексом элемента, причина — ошибка элемента", %{card: card} do
      wire = %{Facade.dump(card) | "tags" => [%{"name" => "a"}, %{"name" => ""}]}

      assert {:error, %Error{module: Card, ns: :codec, code: :invalid_value} = error} = Facade.load(Card, wire)
      assert error.detail == %{field: :tags, index: 1}

      assert %Error{module: Name} = Error.root(error)

      assert {:error, %Error{} = error} = Facade.load(Card, %{Facade.dump(card) | "grid" => [[""]]})
      assert [%{field: :grid, index: 0}, %{field: :grid, index: 0}, _name] = Enum.map(error, & &1.detail)
    end

    test "ошибка entity: — итог", %{card: card} do
      assert {:error, %Error{module: Name}} = Facade.load(Card, %{Facade.dump(card) | "tag" => %{"name" => ""}})
    end

    test "list: не списком — ошибка загрузки поля", %{card: card} do
      assert {:error, %Error{module: Card, ns: :codec, code: :invalid_value, detail: %{field: :tags}}} =
               Facade.load(Card, Map.delete(Facade.dump(card), "tags"))

      assert {:error, %Error{module: Card, code: :invalid_value, detail: %{field: :grid, index: 0}}} =
               Facade.load(Card, %{Facade.dump(card) | "grid" => ["x"]})
    end

    test "default: — при отсутствии ключа; явный null не заменяется", %{card: card} do
      wire = Map.drop(Facade.dump(card), ~w(label flag rank))

      assert {:ok, %Card{label: label, rank: :new, flag: true}} = Facade.load(Card, wire)
      assert label == Name.new!("без имени")

      assert {:error, %Error{module: Status}} = Facade.load(Card, Map.put(Facade.dump(card), "rank", nil))
    end

    test "default: не подменяет записанное значение, в т.ч. false", %{card: card} do
      assert {:ok, %Card{flag: false, rank: :done}} = Facade.load(Card, Facade.dump(card))
    end

    test "значение не того вида — FunctionClauseError", %{card: card} do
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | status: "done"}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | status: nil}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | tag: Name.new!("a")}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | tags: nil}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | count: -1}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{card | meta: []}) end
    end

    test "type: :map без personal: — непрозрачный wire, маркеры $pd проходят как есть", %{card: card} do
      for meta <- [%{"holder" => %{"$pd" => "AQID"}}, %{"holder" => %{"$pd" => nil}}] do
        assert Facade.load(Card, %{Facade.dump(card) | "meta" => meta}) == {:ok, %{card | meta: meta}}
      end
    end

    test "type: :map с personal: false отвергает маркеры $pd", %{} do
      assert {:error, %Error{ns: :codec, code: :sealed_personal_value, detail: %{field: :data}}} =
               Facade.load(GuardedMap, %{"data" => %{"$pd" => "AQID"}})

      assert {:error, %Error{ns: :codec, code: :invalid_value, detail: %{field: :data}}} =
               Facade.load(GuardedMap, %{"data" => %{"$pd" => nil}})
    end
  end

  describe "set:" do
    setup do
      team = %Team{
        roles: MapSet.new([Name.new!("в"), Name.new!("а"), Name.new!("б")]),
        ranks: MapSet.new([2, 10, 1]),
        tags: MapSet.new([%Tag{name: Name.new!("y")}, %Tag{name: Name.new!("x")}]),
        statuses: MapSet.new([:new, :done]),
        levels: MapSet.new([MapSet.new([Name.new!("б"), Name.new!("а")]), MapSet.new()])
      }

      %{team: team}
    end

    test "dump — список, отсортированный по JSON-кодировке wire элемента", %{team: team} do
      assert Facade.dump(team) == %{
               "roles" => ["а", "б", "в"],
               "ranks" => [1, 10, 2],
               "tags" => [%{"name" => "x"}, %{"name" => "y"}],
               "statuses" => [:done, :new],
               "levels" => [["а", "б"], []]
             }
    end

    test "dump не зависит от порядка обхода MapSet" do
      names = for n <- 1..40, do: "р" <> String.pad_leading(Integer.to_string(n), 2, "0")
      roles = MapSet.new(names, &Name.new!/1)
      refute Enum.map(roles, &Prim.unwrap/1) == names

      team = %Team{roles: roles, ranks: MapSet.new(), tags: MapSet.new(), statuses: nil, levels: MapSet.new()}

      assert %{"roles" => ^names} = Facade.dump(team)
    end

    test "dump схлопывает элементы с равным wire" do
      name = Name.new!("а")
      pack = %Pack{marks: MapSet.new([%Mark{name: name}, %Mark{name: name, events: [:renamed]}])}

      assert MapSet.size(pack.marks) == 2
      assert Facade.dump(pack) == %{"marks" => [%{"name" => "а"}]}
    end

    test "round-trip через фасад, enum из строки — cast", %{team: team} do
      assert Facade.load(Team, Facade.dump(team)) == {:ok, team}

      wire = %{Facade.dump(team) | "statuses" => ["new", "done"]}
      assert Facade.load(Team, wire) == {:ok, team}

      team = %{team | statuses: nil}
      assert Facade.load(Team, Facade.dump(team)) == {:ok, team}
    end

    test "load схлопывает повторы и принимает любой порядок", %{team: team} do
      wire = %{Facade.dump(team) | "roles" => ["в", "а", "б", "а"], "ranks" => [2, 1, 2]}

      assert {:ok, %Team{roles: roles, ranks: ranks}} = Facade.load(Team, wire)
      assert roles == team.roles
      assert ranks == MapSet.new([1, 2])
    end

    test "default: [] — при отсутствии ключа; явный null не заменяется", %{team: team} do
      empty = MapSet.new()

      assert {:ok, %Team{ranks: ^empty}} = Facade.load(Team, Map.delete(Facade.dump(team), "ranks"))

      assert {:error, %Error{module: Team, detail: %{field: :ranks}}} =
               Facade.load(Team, %{Facade.dump(team) | "ranks" => nil})
    end

    test "не список — ошибка загрузки поля", %{team: team} do
      assert {:error, %Error{module: Team, ns: :codec, code: :invalid_value, detail: %{field: :roles}}} =
               Facade.load(Team, Map.delete(Facade.dump(team), "roles"))

      assert {:error, %Error{module: Team, code: :invalid_value, detail: %{field: :levels, index: 0}}} =
               Facade.load(Team, %{Facade.dump(team) | "levels" => [1]})
    end

    test "невалидный элемент — ошибка с индексом элемента, причина — ошибка элемента", %{team: team} do
      assert {:error, %Error{module: Team, code: :invalid_value, detail: %{field: :roles, index: 1}} = error} =
               Facade.load(Team, %{Facade.dump(team) | "roles" => ["а", ""]})

      assert %Error{module: Name} = Error.root(error)

      assert {:error, %Error{detail: %{field: :levels, index: 0}} = error} =
               Facade.load(Team, %{Facade.dump(team) | "levels" => [["а", ""], []]})

      assert [%{field: :levels, index: 0}, %{field: :levels, index: 1}, _name] = Enum.map(error, & &1.detail)

      assert {:error, %Error{detail: %{field: :statuses, index: 0}, parent: %Error{module: Status}}} =
               Facade.load(Team, %{Facade.dump(team) | "statuses" => ["lost"]})
    end

    test "значение не MapSet — FunctionClauseError", %{team: team} do
      assert_raise FunctionClauseError, fn -> Facade.dump(%{team | roles: [Name.new!("а")]}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{team | roles: nil}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{team | statuses: [:new]}) end
    end
  end

  describe "map:" do
    setup do
      id = "6f1f8b8e-6b5a-4c47-9d5e-0b7c1d0e8f11"
      owner = "1d2c3b4a-5e6f-4a7b-8c9d-0e1f2a3b4c5d"

      stock = %Stock{
        counts: %{Name.new!("а") => 1, Name.new!("б") => 2},
        titles: %{new: Name.new!("Новый"), done: Name.new!("Готов")},
        tags: %{ID.new!(id) => %Tag{name: Name.new!("x")}},
        owners: %{OwnerID.new!(owner) => MapSet.new([Name.new!("б"), Name.new!("а")])},
        grid: %{"ряд" => %{Name.new!("в") => [:new, :done]}, "пусто" => %{}}
      }

      %{stock: stock, id: id, owner: owner}
    end

    test "dump — объект: ключ — wire-строка ключа, значение — wire значения", %{stock: stock, id: id, owner: owner} do
      assert Facade.dump(stock) == %{
               "counts" => %{"а" => 1, "б" => 2},
               "titles" => %{"new" => "Новый", "done" => "Готов"},
               "tags" => %{id => %{"name" => "x"}},
               "owners" => %{owner => ["а", "б"]},
               "grid" => %{"ряд" => %{"в" => [:new, :done]}, "пусто" => %{}}
             }
    end

    test "round-trip через фасад и через JSON", %{stock: stock} do
      assert Facade.load(Stock, Facade.dump(stock)) == {:ok, stock}
      assert Facade.load(Stock, Jason.decode!(Jason.encode!(Facade.dump(stock)))) == {:ok, stock}

      stock = %{stock | titles: nil}
      assert Facade.load(Stock, Facade.dump(stock)) == {:ok, stock}
    end

    test "default: %{} — при отсутствии ключа; явный null не заменяется", %{stock: stock} do
      assert {:ok, %Stock{tags: tags}} = Facade.load(Stock, Map.delete(Facade.dump(stock), "tags"))
      assert tags == %{}

      assert {:error, %Error{module: Stock, detail: %{field: :tags}}} =
               Facade.load(Stock, %{Facade.dump(stock) | "tags" => nil})
    end

    test "не объект — ошибка загрузки поля", %{stock: stock} do
      assert {:error, %Error{module: Stock, ns: :codec, code: :invalid_value, detail: %{field: :counts}} = error} =
               Facade.load(Stock, %{Facade.dump(stock) | "counts" => [["а", 1]]})

      assert error.parent == nil

      assert {:error, %Error{module: Stock, code: :invalid_value, detail: %{field: :counts}}} =
               Facade.load(Stock, Map.delete(Facade.dump(stock), "counts"))
    end

    test "невалидный ключ или значение — ошибка с ключом в пути, причина — ошибка ключа или значения",
         %{stock: stock, owner: owner} do
      assert {:error, %Error{module: Stock, code: :invalid_value, detail: %{field: :counts, key: ""}} = error} =
               Facade.load(Stock, %{Facade.dump(stock) | "counts" => %{"" => 1}})

      assert %Error{module: Name} = Error.root(error)

      assert {:error, %Error{detail: %{field: :titles, key: "lost"}, parent: %Error{module: Status}}} =
               Facade.load(Stock, %{Facade.dump(stock) | "titles" => %{"lost" => "Потерян"}})

      assert {:error, %Error{detail: %{field: :titles, key: "new"}} = error} =
               Facade.load(Stock, %{Facade.dump(stock) | "titles" => %{"new" => ""}})

      assert %Error{module: Name} = Error.root(error)

      assert {:error, %Error{detail: %{field: :owners, key: ^owner}} = error} =
               Facade.load(Stock, %{Facade.dump(stock) | "owners" => %{owner => ["а", ""]}})

      assert [%{field: :owners, key: ^owner}, %{field: :owners, index: 1}, _name] = Enum.map(error, & &1.detail)

      assert {:error, %Error{} = error} =
               Facade.load(Stock, %{Facade.dump(stock) | "grid" => %{"ряд" => %{"в" => ["lost"]}}})

      assert [%{field: :grid, key: "ряд"}, %{field: :grid, key: "в"}, %{field: :grid, index: 0}, _status] =
               Enum.map(error, & &1.detail)
    end

    test "два wire-ключа, давшие после загрузки один ключ, — ошибка с ключом в пути", %{stock: stock, id: id} do
      hex = String.replace(id, "-", "")
      wire = %{Facade.dump(stock) | "tags" => %{id => %{"name" => "x"}, hex => %{"name" => "y"}}}

      assert {:error,
              %Error{module: Stock, ns: :codec, code: :invalid_value, detail: %{field: :tags, key: ^hex}, parent: nil} =
                error} = Facade.load(Stock, wire)

      assert error.message =~ "совпал после загрузки с ключом #{inspect(id)}"
    end

    test "значение не map — FunctionClauseError", %{stock: stock} do
      assert_raise FunctionClauseError, fn -> Facade.dump(%{stock | counts: [{Name.new!("а"), 1}]}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{stock | counts: nil}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{stock | counts: MapSet.new()}) end
      assert_raise FunctionClauseError, fn -> Facade.dump(%{stock | titles: MapSet.new()}) end
    end
  end

  describe "validate: при загрузке" do
    test "dump не зовёт проверку: невалидное значение уходит в wire" do
      assert Facade.dump(%Ranged{interval: %Core.StructFixture.Interval{from: 2, to: 1}}) ==
               %{"interval" => %{"from" => 2, "to" => 1}}
    end

    test "успешная проверка — {:ok, struct}" do
      assert Facade.load(Slot, %{"name" => "слот", "from" => 1, "to" => 2}) ==
               {:ok, %Slot{name: Name.new!("слот"), from: 1, to: 2}}
    end

    test "доменная ошибка — как есть, не в ns: :codec" do
      assert {:error, %Error{module: Slot, ns: :struct_fixture, code: :inverted, parent: nil}} =
               Facade.load(Slot, %{"name" => "слот", "from" => 2, "to" => 1})
    end

    test "Error.many — как есть" do
      assert {:error, %Error{module: Core.StructFixture.Window, ns: :struct_fixture, code: :invalid} = error} =
               Facade.load(Core.StructFixture.Window, %{"from" => 2, "to" => 1})

      assert [%Error{code: :from}, %Error{code: :to}] = error.errors
    end

    test "неверный возврат проверки — ArgumentError" do
      assert_raise ArgumentError, ~r/вернула :bad/, fn ->
        Facade.load(Core.StructFixture.BadReturn, %{"value" => 1})
      end
    end

    test "ошибка поля побеждает: проверка не вызывается" do
      assert {:error, %Error{module: Name}} = Facade.load(Slot, %{"name" => "", "from" => 2, "to" => 1})
    end

    test "вложенная entity: — проверка своего типа" do
      assert Facade.load(Ranged, %{"interval" => %{"from" => 1, "to" => 2}}) ==
               {:ok, %Ranged{interval: %Core.StructFixture.Interval{from: 1, to: 2}}}

      assert {:error, %Error{module: Core.StructFixture.Interval, ns: :struct_fixture, code: :inverted}} =
               Facade.load(Ranged, %{"interval" => %{"from" => 2, "to" => 1}})
    end

    test "%Destroyed{} на ПДн-месте проходит на вход проверки" do
      assert Facade.load(Core.StructFixture.PersonalValidated, %{"email" => %{"$pd" => nil}}) ==
               {:ok, %Core.StructFixture.PersonalValidated{email: %Core.Es.Personal.Destroyed{}}}
    end

    test "ошибка проверки у типа с ПДн-местом редактируется" do
      assert {:error, %Error{module: Core.StructFixture.Guarded, ns: :struct_fixture, code: :open} = error} =
               Facade.load(Core.StructFixture.Guarded, %{"phone" => "+7 900"})

      assert error.detail == :redacted
      assert error.parent == nil
    end

    test "loadable: false — load/3 и проверка не порождаются" do
      assert Core.Helper.Module.exports?(DumpOnlyValidatedPlugin, :dump, 2)
      refute Core.Helper.Module.exports?(DumpOnlyValidatedPlugin, :load, 3)
    end
  end

  describe "смешанный плагин" do
    test "типы по полям и ручные клаузы — round-trip через фасад" do
      label = %Label{name: Name.new!("x")}
      money = %Money{amount: 150, currency: "RUB"}

      assert MixedFacade.dump(label) == %{"name" => "x"}
      assert MixedFacade.dump(money) == "150 RUB"
      assert MixedFacade.load(Label, MixedFacade.dump(label)) == {:ok, label}
      assert MixedFacade.load(Money, MixedFacade.dump(money)) == {:ok, money}
    end

    test "loadable: false — только dump/2" do
      assert DumpOnlyFacade.dump(%Label{name: Name.new!("x")}) == %{"name" => "x"}
      refute Core.Helper.Module.exports?(DumpOnlyPlugin, :load, 3)
    end

    test "union: варианты по полям, клауза семейства — руками" do
      circle = %Shape.Circle{kind: "circle", radius: 2}
      square = %Shape.Square{kind: "square", side: 3}

      assert MixedFacade.load(Shape, MixedFacade.dump(circle)) == {:ok, circle}
      assert MixedFacade.load(Shape, MixedFacade.dump(square)) == {:ok, square}
      assert {:error, %Error{code: :invalid_value}} = MixedFacade.load(Shape, %{"kind" => "oval"})
    end

    test "сгенерированные и ручные клаузы с @impl — без предупреждений" do
      {_result, diagnostics} =
        Code.with_diagnostics(fn ->
          compile_mixed(:Grouped, [
            quote(do: @impl(true)),
            quote(do: def(dump(%U{} = u, _codec), do: u.b)),
            quote(do: @impl(true)),
            quote(do: def(load(U, wire, _codec), do: {:ok, %U{b: wire}}))
          ])
        end)

      assert diagnostics == []
    end

    test "ручная клауза на тип из fields: — CompileError never match" do
      assert_raise CompileError,
                   ~r/never match — dump\/2 для .*NeverMatch.T \(строка \d+\), load\/3 для .*NeverMatch.T/,
                   fn ->
                     compile_mixed(:NeverMatch, [
                       quote(do: def(dump(%U{} = u, _codec), do: u.b)),
                       quote(do: def(dump(%T{} = t, _codec), do: t.a)),
                       quote(do: def(load(U, wire, _codec), do: {:ok, %U{b: wire}})),
                       quote(do: def(load(T, wire, codec), do: codec.load(T, wire)))
                     ])
                   end
    end

    test "тип из fields: в guard ручной клаузы — CompileError never match" do
      assert_raise CompileError,
                   ~r/never match — dump\/2 для .*GuardNeverMatch.T .*load\/3 для .*GuardNeverMatch.T /,
                   fn ->
                     compile_mixed(:GuardNeverMatch, [
                       quote(do: def(dump(%mod{} = value, _codec) when mod in [T, U], do: value)),
                       quote(
                         do: def(load(type, wire, _codec) when type in [T, U] and is_map(wire), do: {:ok, struct(type)})
                       )
                     ])
                   end
    end

    test "guard `and` из двух `in` — пересечение списков" do
      compile_mixed(:GuardIntersection, [
        quote(do: def(dump(%mod{} = value, _codec) when mod in [T, U] and mod in [U], do: value)),
        quote(do: def(load(type, _wire, _codec) when type in [T, U] and type in [U], do: {:ok, struct(type)}))
      ])
    end

    test "@spec у dump/2 и load/3 — CompileError" do
      assert_raise CompileError, ~r/@spec dump\/2 \(строка \d+\), load\/3 .*контракт задаёт @callback/, fn ->
        compile_mixed(:Spec, [
          quote(do: @spec(dump(U.t(), module()) :: term())),
          quote(do: def(dump(%U{} = u, _codec), do: u.b)),
          quote(do: @spec(load(module(), term(), module()) :: {:ok, term()})),
          quote(do: def(load(U, wire, _codec), do: {:ok, %U{b: wire}}))
        ])
      end
    end
  end

  describe "сборка" do
    test "ручной тип без ручной клаузы dump/2 — CompileError" do
      assert_raise CompileError, ~r/требуется dump\/2 для \[.*Uncovered.U\]/, fn ->
        compile_mixed(:Uncovered, [])
      end
    end

    test "ручной тип без ручной клаузы load/3 — CompileError" do
      assert_raise CompileError, ~r/требуется load\/3 для \[.*UncoveredLoad.U\]/, fn ->
        compile_mixed(:UncoveredLoad, [quote(do: def(dump(%U{} = u, _codec), do: u.b))])
      end
    end

    test "декларативный тип в types: без ручных клауз обслуживается" do
      {{:module, mod, _bytecode, _result}, _binding} =
        Code.eval_quoted(
          quote do
            defmodule Core.Codec.PluginFieldsTest.Declared do
              defmodule T do
                use Core.Struct,
                  fields: [a: [prim: Core.Codec.PluginFieldsTest.Name]]
              end

              use Core.Codec.Plugin,
                types: [Core.Codec.PluginFieldsTest.Declared.T]
            end
          end
        )

      type = Module.concat(mod, T)
      value = struct(type, a: Name.new!("a"))

      assert mod.dump(value, Core.CodecFixture.Prim.Internal) == %{"a" => "a"}
    end

    test "клауза с типами в guard покрывает только их — CompileError" do
      assert_raise CompileError, ~r/требуется load\/3 для \[.*GuardUncovered.U\]/, fn ->
        compile_mixed(:GuardUncovered, [
          quote(do: def(dump(%U{} = u, _codec), do: u.b)),
          quote(do: def(load(type, _wire, _codec) when type in [Map], do: {:ok, struct(type)}))
        ])
      end
    end

    test "клауза с не-литералом первым аргументом покрывает тип" do
      compile_mixed(:Catchall, [
        quote(do: def(dump(value, _codec), do: value)),
        quote(do: def(load(type, _wire, _codec), do: {:ok, struct(type)}))
      ])
    end

    test "loadable: false — ручной load/3 не требуется" do
      compile_mixed(:DumpOnlyMixed, [quote(do: def(dump(%U{} = u, _codec), do: u.b))], loadable: false)
    end

    test "union: без клаузы load/3 семейства — CompileError" do
      assert_raise CompileError, ~r/требуется load\/3 для \[.*NoFamily.Family\]/, fn ->
        compile_mixed(
          :NoFamily,
          [
            quote(do: def(dump(%U{} = u, _codec), do: u.b)),
            quote(do: def(load(U, wire, _codec), do: {:ok, %U{b: wire}}))
          ],
          union: true
        )
      end
    end
  end

  # ---

  defp compile_mixed(name, clauses, opts \\ []) do
    plugin = Module.concat(__MODULE__, name)

    union =
      if Keyword.get(opts, :union, false),
        do: Module.concat(plugin, Family)

    quote do
      defmodule unquote(plugin) do
        defmodule T do
          use Core.Struct,
            fields: [a: [prim: Core.Codec.PluginFieldsTest.Name]]
        end

        defmodule U do
          defstruct [:b]
        end

        use Core.Codec.Plugin,
          types: [T, U],
          loadable: unquote(Keyword.get(opts, :loadable, true)),
          union: unquote(union)

        unquote_splicing(clauses)
      end
    end
    |> Macro.prewalk(fn
      {:__aliases__, _meta, [leaf]} when leaf in ~w(T U)a -> Module.concat(plugin, leaf)
      ast -> ast
    end)
    |> Code.eval_quoted()
  end
end
