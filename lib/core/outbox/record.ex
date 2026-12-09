defmodule Core.Outbox.Record do
  @moduledoc """
  Запись transactional outbox и операции жизненного цикла.

  Переходы (`reserve/4`, `mark_published/3`, `record_failure/4`, `requeue/2`) — единственный
  владелец lifecycle-полей: репозиторий сохраняет посчитанные значения и не повторяет
  арифметику в SQL. Токен аренды структура сохраняет во всех переходах: им `save_results`
  фехтует запись результата. Снимают токен только `Core.Outbox.Repo.release/2` (снятие
  резервации) и `requeue_failed/2` (административный возврат `:failed`).
  """

  import Core.Guard

  alias Core.Option
  alias Core.Outbox
  alias Core.Result

  use Core.Struct,
    fields: [
      id: [prim: Core.Outbox.ID],
      topic: [prim: Core.Outbox.Topic],
      key: [prim: Core.Outbox.Key],
      name: [prim: Core.Outbox.Name],
      payload: [type: :map],
      status: [enum: Core.Outbox.Status],
      attempts: [prim: Core.Outbox.Attempts],
      locked_until: [prim: Core.Outbox.LockedUntil, optional: true, default: nil],
      lease_id: [prim: Core.Outbox.LeaseID, optional: true, default: nil],
      published_at: [prim: Core.Outbox.PublishedAt, optional: true, default: nil],
      errors: [list: [entity: Core.Outbox.RecordError]],
      headers: [map: [key: [type: :string], value: [type: :string]], optional: true, default: nil],
      created_at: [prim: Core.Outbox.CreatedAt],
      updated_at: [prim: Core.Outbox.UpdatedAt, optional: true, default: nil]
    ]

  @typedoc """
  Тело записи outbox.

  Только JSON-объект: колонка `payload` — `:map`, и list/binary/скаляр не дампятся
  (падение на записи). Продюсер — `Es.Outbox.wire_payload/3` — всегда отдаёт map.
  """
  @type payload :: map()
  @type headers :: %{optional(String.t()) => String.t()}

  @doc """
  Создать новую запись outbox (`status: :new`).

  `headers` — MQ-заголовки записи; delivery отдаёт их как есть и ничего не добавляет от себя.
  `nil` — сообщение публикуется без заголовков.
  """
  @spec new(
          Outbox.Topic.t(),
          Outbox.Key.t(),
          Outbox.Name.t(),
          payload(),
          headers() | nil,
          Outbox.CreatedAt.t() | nil
        ) :: Result.t(t())

  def new(topic, key, name, payload, headers \\ nil, created_at \\ nil)

  def new(
        %Outbox.Topic{} = topic,
        %Outbox.Key{} = key,
        %Outbox.Name{} = name,
        payload,
        headers,
        created_at
      )
      when is_plain_map(payload) and is_opt(created_at, Outbox.CreatedAt) and
             (is_nil(headers) or is_plain_map(headers)) do
    with {:ok, attempts} <- Outbox.Attempts.new(0),
         {:ok, created_at} <-
           created_at
           |> Option.to_result()
           |> Result.or_else(fn -> Outbox.CreatedAt.new(DateTime.utc_now()) end) do
      {:ok,
       %__MODULE__{
         id: Outbox.ID.new(),
         topic: topic,
         key: key,
         name: name,
         payload: payload,
         status: :new,
         attempts: attempts,
         locked_until: nil,
         lease_id: nil,
         published_at: nil,
         errors: [],
         headers: headers,
         created_at: created_at,
         updated_at: nil
       }}
    end
  end

  @doc """
  Перевести в `:in_work`, выставить аренду.

  `attempts` не меняет: попытку расходует только record-отказ (`record_failure/4`).
  Transport-отказ и падение цикла до `save_results` возвращают запись в очередь
  без потери окна до `:failed`.

  `lease_id` — токен аренды: результат доставки принимается репозиторием только
  при совпадении токена в строке. Перехват просроченной аренды другим поллером
  меняет токен, и запись результата прежним владельцем становится no-op.
  """
  @spec reserve(t(), Outbox.LockedUntil.t(), Outbox.LeaseID.t(), Outbox.UpdatedAt.t()) ::
          Result.t(t())

  def reserve(
        %__MODULE__{} = record,
        %Outbox.LockedUntil{} = locked_until,
        %Outbox.LeaseID{} = lease_id,
        %Outbox.UpdatedAt{} = at
      ) do
    {:ok,
     %{
       record
       | status: :in_work,
         locked_until: locked_until,
         lease_id: lease_id,
         updated_at: at
     }}
  end

  @doc "Отметить запись опубликованной."
  @spec mark_published(t(), Outbox.PublishedAt.t(), Outbox.UpdatedAt.t()) :: t()

  def mark_published(
        %__MODULE__{} = record,
        %Outbox.PublishedAt{} = published_at,
        %Outbox.UpdatedAt{} = at
      ) do
    %{
      record
      | status: :published,
        published_at: published_at,
        locked_until: nil,
        updated_at: at
    }
  end

  @doc """
  Вернуть запись в очередь после обработки (хвост батча при fail-stop).

  `status: :new`, `locked_until: nil`, без инкремента attempts и без ошибки. Токен аренды
  (`lease_id`) сохраняется: строка ещё будет записана под прежней арендой, и её результат
  примется только при совпадении токена.

  Это не снятие резервации: `Core.Outbox.Repo.release/2` группирует записи по токену,
  фехтует им и обнуляет `lease_id` — там запись покидает обработку целиком.
  """
  @spec requeue(t(), Outbox.UpdatedAt.t()) :: t()

  def requeue(%__MODULE__{} = record, %Outbox.UpdatedAt{} = at) do
    %{record | status: :new, locked_until: nil, updated_at: at}
  end

  @doc """
  Устаревшее имя `requeue/2`.

  Оставлено `@deprecated`-делегатом: `Core.Outbox.Record` публичный, и чужой `Delivery`
  мог звать его. Инвариант тот же — токен аренды сохраняется.
  """
  @deprecated "Используйте requeue/2: возврат записи в очередь сохраняет токен аренды"
  @spec release(t(), Outbox.UpdatedAt.t()) :: t()

  def release(%__MODULE__{} = record, %Outbox.UpdatedAt{} = at), do: requeue(record, at)

  @doc """
  Зафиксировать record-отказ публикации: `attempts` +1.

  При `attempts >= max_attempts` → `:failed`, иначе → `:new` для retry. Transport-отказ
  сюда не попадает: его возвращает `requeue/2` без изменения счётчика.
  """
  @spec record_failure(t(), Outbox.ErrorMessage.t(), Outbox.Attempts.t(), Outbox.UpdatedAt.t()) ::
          Result.t(t())

  def record_failure(
        %__MODULE__{} = record,
        %Outbox.ErrorMessage{} = message,
        %Outbox.Attempts{} = max_attempts,
        %Outbox.UpdatedAt{} = at
      ) do
    with {:ok, attempts} <- Outbox.Attempts.inc(record.attempts),
         {:ok, attempt} <- Outbox.Attempt.new(Outbox.Attempts.value(attempts)) do
      error = Outbox.RecordError.new(attempt, message)

      status =
        if Outbox.Attempts.value(attempts) >= Outbox.Attempts.value(max_attempts),
          do: :failed,
          else: :new

      {:ok,
       %{
         record
         | attempts: attempts,
           errors: record.errors ++ [error],
           locked_until: nil,
           status: status,
           updated_at: at
       }}
    end
  end
end
