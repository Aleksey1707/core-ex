defmodule Core.Web.EventTest do
  use ExUnit.Case,
    async: true

  import OpenApiSpex.TestAssertions

  alias Core.CodecFixture.External
  alias Core.Context
  alias Core.Error
  alias Core.Es.Event.At
  alias Core.Es.Personal
  alias Core.EsFixture.Itinerary
  alias Core.EsFixture.Itinerary.Event.Planned
  alias Core.EventFixture
  alias Core.EventFixture.AggID, as: EventAggID
  alias Core.LabelsFixture
  alias Core.LabelsFixture.AuthorID, as: LabelsAuthorID
  alias Core.LabelsFixture.BaseUnit
  alias Core.LabelsFixture.Event, as: LabelsEvent
  alias Core.LabelsFixture.ItemID
  alias Core.LabelsFixture.ItemQuery
  alias Core.LabelsFixture.SnapshotID
  alias Core.LabelsFixture.Unit
  alias Core.LabelsFixture.UserID, as: LabelsUserID
  alias Core.LabelsFixture.UserQuery
  alias Core.LabelsFixture.WebEvent
  alias Core.Pagination
  alias Core.Version
  alias Core.Web.Response
  alias Core.WebEventFixture.AggID
  alias Core.WebEventFixture.ContactName
  alias Core.WebEventFixture.Event
  alias Core.WebEventFixture.Plain
  alias Core.WebEventFixture.UserID
  alias Core.WebEventFixture.UserRef
  alias Core.WebEventFixture.WithUser
  alias OpenApiSpex.Components
  alias OpenApiSpex.Info
  alias OpenApiSpex.MediaType
  alias OpenApiSpex.OpenApi
  alias OpenApiSpex.Operation
  alias OpenApiSpex.PathItem

  describe "без user_ref:" do
    test "поля конверта, ключи нагрузки в camelCase, by — дамп id" do
      [id, agg, by] = [Core.Es.Event.ID.new(), AggID.new(), UserID.new()]
      at = At.new!(~U[2026-10-14 09:30:00.000000Z])
      payload = %Event.Noted.Payload{first_name: "Анна", extra_data: %{"source_kind" => %{"line_no" => 2}}}
      event = Event.Noted.new(payload, agg, Version.new!(3), by, at, id)

      assert Plain.to_wire(event, %{}) == %{
               id: External.dump(id),
               aggregateId: External.dump(agg),
               aggregateVersion: 3,
               type: "web_event.noted",
               payload: %{"firstName" => "Анна", "extraData" => %{"sourceKind" => %{"lineNo" => 2}}},
               at: External.dump(at),
               by: External.dump(by)
             }
    end

    test "нагрузки нет — payload: nil" do
      assert %{type: "web_event.closed", payload: nil} = Plain.to_wire(closed(UserID.new()), %{})
    end
  end

  describe "ПДн-значение" do
    test "живое — открытым wire-значением, ключи в camelCase, как у поля без subject:" do
      person = UserID.new()
      event = contacted(person, %{"street_name" => "Ленина"})

      assert %{
               payload: %{
                 "personId" => dumped,
                 "contactName" => "Анна",
                 "homeAddress" => %{"streetName" => "Ленина"}
               }
             } = Plain.to_wire(event, %{})

      assert dumped == External.dump(person)
      assert json(Plain.to_wire(event, %{}))["payload"]["contactName"] == "Анна"
    end

    test "уничтоженное — {\"$destroyed\": true}: ключ переживает camelize, nil необязательного — null" do
      person = UserID.new()

      assert %{payload: %{"contactName" => %{"$destroyed" => true}, "homeAddress" => %{"$destroyed" => true}}} =
               Plain.to_wire(Personal.Test.destroyed(contacted(person, %{"street_name" => "Ленина"})), %{})

      assert %{"payload" => %{"personId" => _, "contactName" => %{"$destroyed" => true}, "homeAddress" => nil}} =
               json(Plain.to_wire(Personal.Test.destroyed(contacted(person, nil)), %{}))
    end

    test "вложенное уничтоженное место — {\"$destroyed\": true} по пути, соседние поля открыты" do
      event = planned()
      wire = Plain.to_wire(Personal.Test.destroyed(event), %{})

      assert %{
               payload: %{
                 "steps" => [
                   %{
                     "channel" => "sms",
                     "status" => "pending",
                     "attempts" => 1,
                     "recipient" => %{"$destroyed" => true},
                     "content" => %{"$destroyed" => true}
                   }
                 ]
               }
             } = wire

      assert json(wire)["payload"]["steps"] == [
               %{
                 "channel" => "sms",
                 "status" => "pending",
                 "attempts" => 1,
                 "recipient" => %{"$destroyed" => true},
                 "content" => %{"$destroyed" => true}
               }
             ]
    end

    test "живое вложенное ПДн — открытым wire-значением" do
      assert %{payload: %{"steps" => [%{"recipient" => "Иван", "content" => "Код"}]}} =
               Plain.to_wire(planned(), %{})
    end

    test "Jason.encode дампа в обход Core.Web.Event — отказ на маркере без значения" do
      for event <- [contacted(UserID.new(), nil), Personal.Test.destroyed(contacted(UserID.new(), nil))] do
        assert {:error, %Protocol.UndefinedError{} = error} = Jason.encode(External.dump(event))
        refute Exception.message(error) =~ "Анна"
        assert_raise Protocol.UndefinedError, fn -> Jason.encode!(External.dump(event)) end
      end
    end

    test "живое и уничтоженное проходят схему; схема payload описывает уничтоженное значение" do
      %OpenApi{components: %Components{schemas: %{"Plain" => schema}}} = spec = spec([Plain])
      event = contacted(UserID.new(), %{"street_name" => "Ленина"})

      for event <- [event, Personal.Test.destroyed(event)],
          do: assert_schema(json(Plain.to_wire(event, %{})), "Plain", spec)

      assert schema.properties.payload.description =~ ~s({"$destroyed": true})
      assert schema.properties.payload.description =~ "вложенном"
      assert schema.properties.payload.type == nil and schema.properties.payload.nullable == true
    end
  end

  describe "с user_ref:" do
    test "by — дамп user_ref: от дампа id и имени из словаря ссылок" do
      by = UserID.new()

      assert WithUser.to_wire(closed(by), %{by => "Автор"}).by == %{id: External.dump(by), login: "Автор"}
    end

    test "имени нет — nil в dump:" do
      by = UserID.new()

      assert %{by: %{login: nil}} = WithUser.to_wire(closed(by), %{by => nil})
    end

    test "автора нет в словаре ссылок — ArgumentError" do
      assert_raise ArgumentError, ~r/автор события .*: нет в словаре ссылок/, fn ->
        WithUser.to_wire(closed(UserID.new()), %{})
      end
    end
  end

  describe "страница → wire" do
    test "без подписей: к элементам применён to_wire, total и порядок сохранены" do
      [first, second] = [noted(UserID.new()), noted(UserID.new())]
      page = %Pagination.Result{items: [first, second], total: 7}

      assert Plain.to_wire_page(page, Context.new()) ==
               {:ok,
                %Pagination.Result{
                  items: [Plain.to_wire(first, %{}), Plain.to_wire(second, %{})],
                  total: 7
                }}
    end

    test "labels: true — словарь со всей страницы одним вызовом, title и details на месте" do
      [first, second] = [ItemID.new(), ItemID.new()]
      by = LabelsUserID.new()
      events = [linked(first, by), linked(second, by)]
      names = %{first => "Позиция 1", second => "Позиция 2", by => "Автор"}
      page = %Pagination.Result{items: events, total: 12}

      assert {:ok, %Pagination.Result{items: [one, two], total: 12}} =
               WebEvent.to_wire_page(page, Context.new(%{names: names}))

      assert [one.id, two.id] == Enum.map(events, &External.dump(&1.id))
      assert %{title: "Позиция связана", by: %{id: dumped_by, login: "Автор"}} = one
      assert dumped_by == External.dump(by)

      assert Enum.any?(
               one.details,
               &match?(%{label: "Позиция", kind: "ref", value: %{name: "Позиция 1"}}, &1)
             )

      assert_received {:get_names, ItemQuery, items}
      assert Enum.sort(items) == Enum.sort([first, second])
      assert_received {:get_names, UserQuery, users}
      assert users == [by]
      refute_received {:get_names, _resolver, _ids}
    end

    test "пустая страница — словарь не читается, total сохранён" do
      for module <- [Plain, WebEvent] do
        assert module.to_wire_page(%Pagination.Result{items: [], total: 0}, Context.new()) ==
                 {:ok, %Pagination.Result{items: [], total: 0}}
      end

      assert WebEvent.to_wire_page(%Pagination.Result{items: [], total: 5}, Context.new()) ==
               {:ok, %Pagination.Result{items: [], total: 5}}

      refute_received {:get_names, _resolver, _ids}
    end

    test "plain-профиль без user_ref: словарь не читается, неразрешённый id — не отказ" do
      by = LabelsUserID.new()
      event = LabelsEvent.Closed.new(EventAggID.new(), Version.new(), by, At.now!())
      page = %Pagination.Result{items: [event], total: 1}

      assert {:ok, %Pagination.Result{items: [one], total: 1}} = Plain.to_wire_page(page, Context.new())
      assert one.by == External.dump(by)
      refute_received {:get_names, _resolver, _ids}
    end

    test "профиль с user_ref: словарь читается и резолвер получает автора" do
      by = LabelsUserID.new()
      event = LabelsEvent.Closed.new(EventAggID.new(), Version.new(), by, At.now!())
      page = %Pagination.Result{items: [event], total: 1}

      assert {:ok, %Pagination.Result{items: [one]}} =
               WebEvent.to_wire_page(page, Context.new(%{names: %{by => "Автор"}}))

      assert one.by == %{id: External.dump(by), login: "Автор"}
      assert_received {:get_names, UserQuery, [^by]}
    end

    test "отказ резолвера — итог функции, а не частичный словарь" do
      [first, second] = [ItemID.new(), ItemID.new()]
      by = LabelsUserID.new()
      names = %{first => "Позиция 1", by => "Автор"}
      page = %Pagination.Result{items: [linked(first, by), linked(second, by)], total: 2}

      assert {:error, %Error{code: :not_found, ns: ItemQuery, detail: [^second]}} =
               WebEvent.to_wire_page(page, Context.new(%{names: names}))
    end

    test "id вне словаря ссылок — ArgumentError на странице" do
      page = %Pagination.Result{items: [noted(UserID.new())], total: 1}

      assert_raise ArgumentError, ~r/автор события .*: нет в словаре ссылок/, fn ->
        WithUser.to_wire_page(page, Context.new())
      end
    end
  end

  describe "схема" do
    test "дамп и страница каждой конфигурации проходят схему того же use и Response.Schema.page/1" do
      [by, labelled_by] = [UserID.new(), LabelsFixture.UserID.new()]
      noted = noted(by)
      labelled = LabelsFixture.Event.Closed.new(EventFixture.AggID.new(), Version.new(), labelled_by, At.now!())
      destroyed = Personal.Test.destroyed(labelled_contacted(labelled_by))

      for {module, event, refs} <- [
            {Plain, noted, %{}},
            {Plain, closed(by), %{}},
            {WithUser, noted, %{by => "Автор"}},
            {WithUser, closed(by), %{by => nil}},
            {LabelsFixture.WebEvent, labelled, %{labelled_by => "Автор"}},
            {Plain, Personal.Test.destroyed(contacted(by, %{"street_name" => "Ленина"})), %{}},
            {LabelsFixture.WebEvent, destroyed, %{labelled_by => "Автор"}}
          ] do
        title = List.last(Module.split(module))
        page = %Pagination.Result{items: [event, event], total: 7}

        assert_schema(json(module.to_wire(event, refs)), title, spec([module]))
        assert {:ok, _} = cast_page(Response.success(Response.page_data(page, &module.to_wire(&1, refs))), module)
      end
    end

    test "названия от последнего сегмента имени модуля, все поля обязательны, by — строка или schema:" do
      %OpenApi{components: %Components{schemas: schemas}} = spec([Plain, WithUser])
      fields = ~w(id aggregateId aggregateVersion type payload at by)a

      assert %{type: :object, additionalProperties: nil, required: required, properties: properties} = schemas["Plain"]
      assert Enum.sort(required) == Enum.sort(fields)
      assert Enum.sort(Map.keys(properties)) == Enum.sort(fields)

      assert %{
               type: %{type: :string, enum: nil},
               aggregateVersion: %{type: :integer, minimum: 1},
               payload: %{type: nil, nullable: true},
               at: %{type: :string, format: :"date-time"},
               by: %{type: :string}
             } = properties

      assert %{properties: %{by: %OpenApiSpex.Reference{"$ref": "#/components/schemas/UserRef"}}} = schemas["WithUser"]
      assert Map.has_key?(schemas, "UserRef")
    end

    test "labels: true — title и details со схемой сведений Detail" do
      %OpenApi{components: %Components{schemas: %{"WebEvent" => schema}}} = spec([LabelsFixture.WebEvent])

      assert %{
               required: required,
               properties: %{
                 title: %{type: :string},
                 details: %{type: :array, items: %OpenApiSpex.Reference{"$ref": "#/components/schemas/WebEventDetail"}}
               }
             } = schema

      assert :title in required and :details in required
    end

    test "новое поле события проходит схему" do
      wire = json(Map.put(Plain.to_wire(noted(UserID.new()), %{}), :seq, 1))

      assert_schema(wire, "Plain", spec([Plain]))
    end

    test "форма вне схемы — отказ" do
      by = UserID.new()
      %OpenApi{components: %Components{schemas: schemas}} = spec = spec([Plain, WithUser])
      plain = json(Plain.to_wire(noted(by), %{}))
      with_user = json(WithUser.to_wire(noted(by), %{by => "Автор"}))

      for {wire, title} <- [
            {%{plain | "aggregateVersion" => 0}, "Plain"},
            {%{plain | "at" => "14.10.2026"}, "Plain"},
            {Map.delete(plain, "payload"), "Plain"},
            {%{plain | "by" => %{"id" => "u1", "login" => nil}}, "Plain"},
            {%{with_user | "by" => "u1"}, "WithUser"}
          ] do
        assert {:error, _} = OpenApiSpex.cast_value(wire, schemas[title], spec), inspect(wire)
      end
    end
  end

  describe "отказ сборки" do
    test "без codec: — CompileError" do
      assert_raise CompileError, ~r/Web.Event: нет обязательных опций: \[:codec\]/, fn ->
        compile_event(:NoCodec, [])
      end
    end

    test "codec: без dump/1 — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: codec: модуль URI должен экспортировать dump\/1$/, fn ->
        compile_event(:BadCodec, codec: URI)
      end
    end

    test "неизвестная опция — CompileError" do
      assert_raise CompileError, ~r/Web.Event: неизвестные опции: \[:title\]/, fn ->
        compile_event(:Unknown, codec: External, title: true)
      end
    end

    test "опечатка в ключе — при раскрытии, с меткой" do
      assert_raise CompileError, ~r/^Web.Event: неизвестные опции: \[:user_rf\]$/, fn ->
        {:ok, env} = Macro.Env.define_require(__ENV__, [], Core.Web.Event)
        Macro.expand(quote(do: Core.Web.Event.__using__(codec: External, user_rf: [])), env)
      end
    end

    test "атрибут в опции-литерале — «ожидается литерал»" do
      assert_raise CompileError, ~r/^Web.Event: codec: ожидается литерал, получено @codec$/, fn ->
        compile_event(:AttrCodec, quote(do: [codec: @codec]))
      end
    end

    test "неверное выражение в user_ref: — в теле, с меткой" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: ожидается keyword opts, получено "ref"$/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Web.EventTest.AttrUserRef do
              @user_ref "ref"
              use Core.Web.Event,
                codec: Core.CodecFixture.External,
                user_ref: @user_ref
            end
          end
        )
      end
    end

    test "labels: true без user_ref: — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: labels: true требует user_ref:/, fn ->
        compile_event(:LabelsNoUserRef, codec: External, labels: true)
      end

      assert_raise CompileError, ~r/^Web.Event: labels: true требует user_ref:/, fn ->
        compile_event(:LabelsNilUserRef, codec: External, user_ref: nil, labels: true)
      end
    end

    test "labels: true при user_ref: выражением со значением nil — в теле, с меткой" do
      assert_raise CompileError, ~r/^Web.Event: labels: true требует user_ref:/, fn ->
        Code.eval_quoted(
          quote do
            defmodule Core.Web.EventTest.AttrNilUserRef do
              @user_ref nil
              use Core.Web.Event,
                codec: Core.CodecFixture.External,
                user_ref: @user_ref,
                labels: true
            end
          end
        )
      end
    end

    test "labels: не boolean — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: labels: ожидается boolean, получено :yes$/, fn ->
        compile_event(:LabelsNotBoolean, codec: External, user_ref: user_ref(), labels: :yes)
      end
    end

    test "user_ref: без dump: — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: нет обязательных опций: \[:dump\]$/, fn ->
        compile_event(:NoDump, codec: External, user_ref: [schema: UserRef])
      end
    end

    test "user_ref: с неизвестной опцией — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: неизвестные опции: \[:login\]$/, fn ->
        compile_event(:UnknownRef, codec: External, user_ref: [login: true] ++ user_ref())
      end
    end

    test "dump: не захват функции арности 2 — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: dump: ожидается захват функции арности 2/, fn ->
        compile_event(:Arity, codec: External, user_ref: [dump: &Kernel.inspect/1, schema: UserRef])
      end
    end

    test "user_ref: без schema: при open_api_spex — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: нет обязательных опций: \[:schema\]$/, fn ->
        compile_event(:NoSchema, codec: External, user_ref: [dump: &WithUser.user_ref/2])
      end
    end

    test "schema: не схема OpenApiSpex — CompileError" do
      assert_raise CompileError, ~r/^Web.Event: user_ref: schema: модуль URI должен экспортировать schema\/0$/, fn ->
        compile_event(:BadSchema, codec: External, user_ref: [dump: &WithUser.user_ref/2, schema: URI])
      end
    end

    test "open_api_spex у приложения, core собран без него — CompileError с подсказкой пересборки" do
      message = ~r/^Web.Event: open_api_spex есть, но core собран без него.*mix deps.compile core --force$/

      assert_raise CompileError, message, fn -> Core.Web.Event.schema_built!({:error, :nofile}) end

      assert Core.Web.Event.schema_built!(Code.ensure_compiled(Core.Web.Event.Schema)) == :ok
    end
  end

  # ---

  defp closed(by), do: Event.Closed.new(AggID.new(), Version.new(), by, At.now!())

  defp contacted(person, address) do
    payload = Event.Contacted.Payload.new(person, ContactName.new!("Анна"), address)

    Event.Contacted.new(payload, AggID.new(), Version.new(), UserID.new(), At.now!())
  end

  defp labelled_contacted(by) do
    payload =
      LabelsFixture.Event.Contacted.Payload.new(
        LabelsFixture.Holder.new!("Анна"),
        %LabelsFixture.Address{city: LabelsFixture.Name.new!("Казань")},
        [],
        by,
        nil
      )

    LabelsFixture.Event.Contacted.new(payload, EventFixture.AggID.new(), Version.new(), by, At.now!())
  end

  defp noted(by) do
    payload = %Event.Noted.Payload{first_name: "Анна", extra_data: %{"source_kind" => %{"line_no" => 2}}}

    Event.Noted.new(payload, AggID.new(), Version.new!(3), by, At.now!())
  end

  defp linked(item, by) do
    payload =
      struct!(
        LabelsEvent.Linked.Payload,
        item: item,
        items: [],
        owner: by,
        author: LabelsAuthorID.new!(by),
        snapshot: SnapshotID.new(),
        unit: Unit.new!("kg"),
        base_unit: BaseUnit.new!("pc")
      )

    LabelsEvent.Linked.new(payload, EventAggID.new(), Version.new(), by, At.now!())
  end

  defp planned do
    step = %Itinerary.Step{
      channel: "sms",
      status: "pending",
      attempts: 1,
      recipient: Itinerary.Recipient.new!("Иван"),
      content: Itinerary.Content.new!("Код")
    }

    Planned.new(
      Planned.Payload.new([step]),
      Itinerary.ID.new(),
      Version.new!(1),
      Core.EsFixture.UserID.new(),
      At.new!(~U[2026-11-18 09:00:00.000000Z])
    )
  end

  defp user_ref, do: [dump: &WithUser.user_ref/2, schema: UserRef]

  # Страница — через спеку операции: модуль события в page/1 резолвится, как у приложения.
  defp cast_page(body, module) do
    operation = %Operation{
      operationId: "index",
      responses: %{
        200 => %OpenApiSpex.Response{
          description: "Страница событий",
          content: %{"application/json" => %MediaType{schema: Response.Schema.page(module)}}
        }
      }
    }

    %OpenApi{paths: %{"/" => %PathItem{get: %Operation{responses: %{200 => response}}}}} =
      spec = OpenApiSpex.resolve_schema_modules(%{spec([]) | paths: %{"/" => %PathItem{get: operation}}})

    %{content: %{"application/json" => %MediaType{schema: schema}}} = response

    OpenApiSpex.cast_value(json(body), schema, spec)
  end

  defp json(body), do: Jason.decode!(Jason.encode!(body))

  defp spec(modules) do
    OpenApiSpex.add_schemas(
      %OpenApi{
        info: %Info{title: "Core.Web.EventTest", version: "0"},
        paths: %{},
        components: %Components{schemas: %{}}
      },
      modules
    )
  end

  defp compile_event(name, opts) do
    module = Module.concat(__MODULE__, name)

    Code.eval_quoted(
      quote do
        defmodule unquote(module) do
          use Core.Web.Event,
              unquote(opts)
        end
      end
    )
  end
end
