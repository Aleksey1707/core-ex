defmodule Core.Otel.Span do
  @moduledoc """
  Аннотация `@span` над `def` и `defp`: оборачивает тело функции в span `Core.Otel`.

  Владелец аннотации `Core.DefAnnotation` (ADR-0102, ADR-0104): `use Core.Otel.Span` ставит
  движок с атрибутом `@span` и видами `[:def, :defp]`.

  ## Значение

  - `@span "checkout submit"` — имя span'а как есть;
  - `@span [name: "checkout submit", kind: :client, attributes: %{"checkout.provider" => "acme"}]` —
    keyword; `name:` не обязателен, `kind:` по умолчанию `:internal`, `attributes:` по умолчанию
    `%{}`;
  - `@span []` — дефолт: имя `"<Модуль>.<функция>/<арность>"`, `kind: :internal`, без атрибутов.

  Атрибуты статические: их значения известны на сборке. Динамические значения функция ставит сама
  через `Core.Otel.set_attributes/1`.

  Scope span'а — модуль функции: код потребителя не выглядит в бэкенде как код `:core`.
  Без SDK все вызовы no-op.

  ## Ошибки

  Исключение и `exit` из тела записываются `Core.Otel.record_exception/3` и поднимаются заново;
  `throw` не является исключением и статус span'а не меняет. `{:error, %Core.Error{kind: :app}}`
  записывается `Core.Otel.record_error/1`. Доменный отказ (`kind: :domain`) и прочие результаты
  статус span'а не меняют. Результат функции не меняется.

  `defmacro`, `defdelegate` и `defguard` движок не поддерживает; `@span` над ними — `CompileError`.
  """

  @behaviour Core.DefAnnotation

  alias Core.DefAnnotation.Context
  alias Core.Error
  alias Core.Helper
  alias Core.Otel

  @label "Span"
  @definition_kinds ~w(def defp)a
  @annotation_keys ~w(name kind attributes)a
  @span_kinds Core.Otel.__span_kinds__()

  # ===== подключение =====

  @doc "Подключить аннотацию `@span` к `def` и `defp` модуля."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, [], [], @label)
    Helper.Opts.literal!(opts, [], @label)

    Core.DefAnnotation.install(__CALLER__, __MODULE__,
      attribute: :span,
      label: @label,
      kinds: @definition_kinds
    )
  end

  # ===== аннотация =====

  @doc false
  @impl true
  @spec declare(Context.t()) :: Core.Result.t(term(), Core.DefAnnotation.reason())

  def declare(%Context{value: value} = ctx) when is_binary(value) do
    with {:ok, name} <- explicit_name(value),
         {:ok, attributes} <- escape(%{}),
         do: {:ok, state(name, :internal, attributes, ctx)}
  end

  def declare(%Context{value: value} = ctx) when is_list(value) do
    with :ok <- validate_keys(value),
         {:ok, name} <- name(value, ctx),
         {:ok, kind} <- kind(value),
         {:ok, attributes} <- attributes(value),
         {:ok, attributes} <- escape(attributes),
         do: {:ok, state(name, kind, attributes, ctx)}
  end

  def declare(%Context{value: value}), do: error("ожидается строка или keyword, получено #{inspect(value)}")

  @doc false
  @impl true
  @spec wrap(Context.t(), term(), Macro.t()) :: Core.Result.t(Macro.t(), Core.DefAnnotation.reason())

  def wrap(%Context{}, %{name: name, opts: opts}, body) do
    {:ok,
     quote generated: true do
       Core.Otel.Span.__run__(unquote(name), unquote(opts), fn -> unquote(body) end)
     end}
  end

  # ---

  defp state(name, kind, attributes, %Context{env: %Macro.Env{module: module}}),
    do: %{name: name, opts: [kind: kind, attributes: attributes, scope: module]}

  defp validate_keys(value) do
    with :ok <- keyword(value),
         :ok <- known_keys(value),
         do: unique_keys(value)
  end

  defp name(value, ctx) do
    case Keyword.fetch(value, :name) do
      :error -> {:ok, default_name(ctx)}
      {:ok, name} -> explicit_name(name)
    end
  end

  defp default_name(%Context{env: %Macro.Env{module: module}, function: {name, arity}}),
    do: "#{inspect(module)}.#{name}/#{arity}"

  defp explicit_name(name) when is_binary(name) and name != "", do: {:ok, name}
  defp explicit_name(name), do: error("имя — непустая строка, получено #{inspect(name)}")

  defp keyword(value) do
    ensure(Keyword.keyword?(value), "ожидается keyword, получено #{inspect(value)}")
  end

  defp known_keys(value) do
    case Enum.uniq(Keyword.keys(value)) -- @annotation_keys do
      [] -> :ok
      unknown -> error("неизвестные ключи: #{inspect(unknown)}")
    end
  end

  defp unique_keys(value) do
    keys = Keyword.keys(value)
    repeated = Enum.uniq(keys -- Enum.uniq(keys))

    ensure(repeated == [], "повтор ключей: #{inspect(repeated)}")
  end

  defp ensure(true, _text), do: :ok
  defp ensure(false, text), do: error(text)

  defp kind(value) do
    case Keyword.get(value, :kind, :internal) do
      kind when kind in @span_kinds -> {:ok, kind}
      kind -> error("kind: ожидается одно из #{inspect(@span_kinds)}, получено #{inspect(kind)}")
    end
  end

  defp attributes(value) do
    case Keyword.get(value, :attributes, %{}) do
      attributes when is_map(attributes) ->
        case Enum.reject(Map.keys(attributes), &is_binary/1) do
          [] -> {:ok, attributes}
          keys -> error("attributes: ключи — строки, получено: #{inspect(keys)}")
        end

      attributes ->
        error("attributes: ожидается карта, получено #{inspect(attributes)}")
    end
  end

  defp escape(attributes) do
    {:ok, Macro.escape(attributes)}
  rescue
    error in ArgumentError -> error("attributes не сохраняются в коде: #{Exception.message(error)}")
  end

  defp error(text), do: {:error, "@span: #{text}"}

  # ===== выполнение =====

  @doc false
  @spec __run__(String.t(), keyword(), (-> result)) :: result when result: var

  def __run__(name, opts, fun) when is_binary(name) and is_list(opts) and is_function(fun, 0) do
    Otel.span(name, fn -> run_recorded(fun) end, opts)
  end

  # ---

  defp run_recorded(fun) do
    case fun.() do
      {:error, %Error{kind: :app} = error} = result ->
        :ok = Otel.record_error(error)
        result

      result ->
        result
    end
  rescue
    error ->
      :ok = Otel.record_exception(:error, error, __STACKTRACE__)
      reraise error, __STACKTRACE__
  catch
    :exit, reason ->
      :ok = Otel.record_exception(:exit, reason, __STACKTRACE__)
      :erlang.raise(:exit, reason, __STACKTRACE__)
  end
end
