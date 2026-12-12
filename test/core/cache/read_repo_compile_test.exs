defmodule Core.Cache.ReadRepoCompileTest do
  @moduledoc """
  Отказы `use Core.Cache.ReadRepo` — компиляционные, как у остальных билдеров.
  """

  use ExUnit.Case,
    async: false

  defmodule NoGet do
    @moduledoc false

    @callback list(context :: Core.Context.t(), opts :: keyword()) :: [term()]
  end

  defmodule GetAt do
    @moduledoc false

    @callback get(
                id :: term(),
                version :: Core.Version.expected(),
                context :: Core.Context.t(),
                opts :: keyword()
              ) :: Core.Result.t(term())

    @callback get_at(
                id :: term(),
                version :: Core.Version.t(),
                context :: Core.Context.t(),
                opts :: keyword()
              ) :: Core.Result.t(term())
  end

  test "behaviour без get/4 — CompileError" do
    assert_raise CompileError, ~r/Cache\.ReadRepo: behaviour: .*get\/4/, fn ->
      compile(NoGet, "NoGet")
    end
  end

  test "behaviour состояния на версии с get_at — CompileError" do
    assert_raise CompileError, ~r/Cache\.ReadRepo: behaviour: .*get_at/, fn ->
      compile(GetAt, "GetAt")
    end
  end

  test "scope не литерал — CompileError" do
    assert_raise CompileError, ~r/Cache\.ReadRepo: scope: ожидается литерал/, fn ->
      compile_source("""
        @scope {Core.CacheReadRepoFixture.Scope, :scope}
        use Core.Cache.ReadRepo,
          behaviour: #{inspect(Core.CacheReadRepoFixture.ReadRepo)},
          scope: @scope
      """)
    end
  end

  test "scope не {Модуль, :функция} — CompileError" do
    assert_raise CompileError, ~r/Cache\.ReadRepo: scope: ожидается \{Модуль, :функция\}/, fn ->
      compile_source("""
        use Core.Cache.ReadRepo,
          behaviour: #{inspect(Core.CacheReadRepoFixture.ReadRepo)},
          scope: :all
      """)
    end
  end

  # ---

  defp compile_source(body) do
    module = Module.concat([__MODULE__, :"Compiled#{System.unique_integer([:positive])}"])

    Code.compile_string("""
    defmodule #{inspect(module)} do
      @moduledoc false

      #{body}
    end
    """)
  end

  defp compile(behaviour, name) do
    module = Module.concat([__MODULE__, :"Compiled#{name}#{System.unique_integer([:positive])}"])

    Code.compile_string("""
    defmodule #{inspect(module)} do
      @moduledoc false

      use Core.Cache.ReadRepo, behaviour: #{inspect(behaviour)}
    end
    """)
  end
end
