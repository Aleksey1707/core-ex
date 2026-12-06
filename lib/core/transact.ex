defmodule Core.Transact do
  @moduledoc """
  Аннотация `@transact` над `def` и `defp`: тело функции исполняется в транзакции команды
  `Core.Es.Transact.run/2` с повтором после отказа хранилища.

  Владелец аннотации `Core.DefAnnotation` (ADR-0102, ADR-0105): `use Core.Transact` ставит движок
  с атрибутом `@transact` и видами `[:def, :defp]`. Runtime один — `Core.Es.Transact.run/2`;
  своего `run/2` модуль не заводит.

  ## Значение

  - `@transact []` — дефолт: `retries: 3`, `dao` — `Core.Config.dao/0` в рантайме вызова;
  - `@transact retries: 5` — предел повторов после отказа хранилища, целое > 0;
  - `@transact dao: SomeDAO` — репозиторий транзакции и проверки «вне транзакции»;
  - `@transact retries: 5, dao: SomeDAO` — вместе.

  Значение — литеральный keyword опций `run/2`; проверяется на сборке той же схемой, что и
  runtime (скрытый валидатор `Core.Es.Transact`). Не-keyword, неизвестный ключ и `retries: 0` —
  `CompileError` `<label>: <fun>/<arity>: @transact: <сообщение>`; опции у `use` —
  `CompileError` `<label>: <сообщение>`. Аннотация относится к функции (имя и арность), а не к
  клаузе: атрибут ставится перед первой клаузой. `@doc` у `defp` не требуется.

  ## Исходы

  Семантика наследуется от `run/2`:

  - результат тела не меняется: `:ok`, `{:ok, _}`, `{:error, _}`; `{:error, _}` откатывает
    транзакцию, исключение пробрасывается;
  - повторяется только отказ хранилища — `%Core.Error{code: :version_mismatch}` с
    `source: :storage` в detail; тело при повторе исполняется заново, поэтому оно MUST быть
    идемпотентным;
  - вызов внутри уже открытой транзакции `dao` — `ArgumentError` с меткой runtime
    (`Es.Transact: run вызван внутри транзакции…`);
  - `dao:` по умолчанию — `Core.Config.dao/0`, прочитанный в рантайме вызова.

  ## Слои и место

  Порядок `use`: `Core.Options` → `Core.Otel.Span` → `Core.Transact` (первый `use` — внешний):
  схема опций проверяется до открытия транзакции, span один на команду и покрывает все повторы.

  Аннотация storage-kind-agnostic: подходит event-sourced и state-stored агрегатам. Ставится на
  usecase-функцию, содержащую и чтение, и запись агрегата (`docs/rules/20-agreements.md`,
  «Load/save агрегата — в одной функции»), а не на repo-функцию: `insert`/`update`/`persist`
  сами открывают вложенную транзакцию на том же соединении, и аннотация над ними транзакцию
  только дублирует. Функции, открывающие `Es.Transact` сами (`Core.Es.Aggregate.Process.execute`),
  аннотировать MUST NOT: вложенный вызов — `ArgumentError`.

  У state-stored агрегата `insert`/`update`/`persist` открывают вложенную транзакцию на том же
  соединении, а `delete` своей транзакции не открывает — аннотация делает чтение и удаление
  атомарными. При `repo:` у write-репозитория `dao:` аннотации MUST совпадать с ним.
  `outbox: :none` отключает только публикацию: поток событий и отказ хранилища остаются.
  """

  @behaviour Core.DefAnnotation

  alias Core.DefAnnotation.Context
  alias Core.Helper

  @label "Transact"
  @definition_kinds ~w(def defp)a

  # ===== подключение =====

  @doc "Подключить аннотацию `@transact` к `def` и `defp` модуля."
  defmacro __using__(opts) do
    opts = Helper.Opts.expand!(opts, __CALLER__, @label)
    Helper.Opts.validate!(opts, [], [], @label)
    Helper.Opts.literal!(opts, [], @label)

    Core.DefAnnotation.install(__CALLER__, __MODULE__,
      attribute: :transact,
      label: @label,
      kinds: @definition_kinds
    )
  end

  # ===== аннотация =====

  @doc false
  @impl true
  @spec declare(Context.t()) :: Core.Result.t(term(), Core.DefAnnotation.reason())

  def declare(%Context{value: value}) do
    case Core.Es.Transact.__validate_opts__(value) do
      {:ok, opts} -> {:ok, opts}
      {:error, reason} -> {:error, "@transact: #{reason}"}
    end
  end

  @doc false
  @impl true
  @spec wrap(Context.t(), term(), Macro.t()) :: Core.Result.t(Macro.t(), Core.DefAnnotation.reason())

  def wrap(%Context{}, opts, body) do
    {:ok,
     quote generated: true do
       Core.Es.Transact.run(fn -> unquote(body) end, unquote(Macro.escape(opts)))
     end}
  end
end
