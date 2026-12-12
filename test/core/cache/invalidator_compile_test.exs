defmodule Core.Cache.InvalidatorCompileTest do
  @moduledoc """
  Отказы `use Core.Cache.Invalidator` — компиляционные, как у остальных билдеров.
  """

  use ExUnit.Case,
    async: false

  alias Core.CacheInvalidatorFixture
  alias Core.CacheReadRepoFixture.Cached
  alias Core.EsFixture.Account

  @outbox inspect(Account.Outbox)
  @codec inspect(Account.Event.Codec)

  test "обязательные опции cache: и topics — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: нет обязательных опций: \[:cache\]/, fn ->
      compile("""
        use Core.Cache.Invalidator, topics: []
      """)
    end

    assert_raise CompileError, ~r/Cache\.Invalidator: нет обязательных опций: \[:topics\]/, fn ->
      compile("""
        use Core.Cache.Invalidator, cache: #{inspect(Cached)}
      """)
    end
  end

  test "политика топика обязательна и только :id | :all" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: нет обязательных опций: \[:policy\]/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{#{@outbox}, []}]
      """)
    end

    assert_raise CompileError, ~r/Cache\.Invalidator: topics: policy: ожидается :id или :all/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{#{@outbox}, policy: :some}]
      """)
    end
  end

  test "элемент topics: не {источник, opts} — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: ожидается \{Модуль outbox \| строка, opts\}/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [#{inspect(Cached)}]
      """)
    end
  end

  test "строковый топик без events: и без id: при :id — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: events: у строкового топика обязательна/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{"accounts", policy: :all}]
      """)
    end

    assert_raise CompileError, ~r/Cache\.Invalidator: topics: id: у строкового топика с policy: :id обязательна/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{"accounts", policy: :id, events: {#{@codec}, :types}}]
      """)
    end
  end

  test "id: :aggregate у строкового топика — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: id: :aggregate — только у топика-модуля/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [
            {"accounts", policy: :id, id: :aggregate, events: {#{@codec}, :types}}
          ]
      """)
    end
  end

  test "id: при policy: :all — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: id: только у топика с policy: :id/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{#{@outbox}, policy: :all, id: :aggregate}]
      """)
    end
  end

  test "строки тегов вместо {Кодек, :функция} — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: events: строки тегов запрещены/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{"accounts", policy: :all, events: ["account.renamed"]}]
      """)
    end
  end

  test "подмножество вне тегов кодека — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: events: теги вне кодека/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [
            {"accounts",
             policy: :all,
             events: {#{inspect(CacheInvalidatorFixture.BadCodec)}, :foreign}}
          ]
      """)
    end
  end

  test "функция id не экспортируется — CompileError" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: id: .*missing\/1/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [
            {#{@outbox}, policy: :id, id: {#{inspect(CacheInvalidatorFixture.CustomID)}, :missing}}
          ]
      """)
    end
  end

  test "on_invalid_id: только :invalidate_all | :skip" do
    assert_raise CompileError, ~r/Cache\.Invalidator: on_invalid_id: ожидается :invalidate_all или :skip/, fn ->
      compile("""
        use Core.Cache.Invalidator,
          cache: #{inspect(Cached)},
          topics: [{#{@outbox}, policy: :id}],
          on_invalid_id: :skip_all
      """)
    end
  end

  test "опции-выражения — CompileError «ожидается литерал»" do
    assert_raise CompileError, ~r/Cache\.Invalidator: topics: ожидается литерал/, fn ->
      compile("""
        @topics [{#{@outbox}, policy: :id}]
        use Core.Cache.Invalidator, cache: #{inspect(Cached)}, topics: @topics
      """)
    end
  end

  # ---

  defp compile(body) do
    module = Module.concat([__MODULE__, :"Compiled#{System.unique_integer([:positive])}"])

    Code.compile_string("""
    defmodule #{inspect(module)} do
      @moduledoc false

      #{body}
    end
    """)
  end
end
