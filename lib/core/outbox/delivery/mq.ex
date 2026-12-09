defmodule Core.Outbox.Delivery.Mq do
  @moduledoc """
  Доставка outbox-записи через `Mq.Writer` (RabbitMQ Stream или Kafka).

  Headers: `record.headers` как есть; `nil` — сообщение без заголовков.
  Delivery ничего не добавляет от себя — заголовки задаёт продюсер записи.
  Body: JSON через `Jason.encode` (`Record.payload` — всегда JSON-объект).

  `publish_many/2` кодирует записи по порядку и вызывает `Writer.put_many/2`
  (один round-trip); стоп на первой ошибке encode/publish. Возвращаемый индекс —
  всегда первая **неопубликованная** запись: при ошибке encode в середине пачки
  успешно закодированный префикс сначала публикуется, и лишь потом отдаётся ошибка.

  ## Класс отказа

  Ошибка `to_message/1` (Topic/Key/headers) и `Jason.encode` — `:record`: запись
  неотправляема. Отказ `Writer.put_many/2` — `:transport`, кроме кодов, которыми writer
  отвергает саму запись: `:invalid_body`, `:invalid_key`, `:invalid_headers`,
  `:encode_failed` (`Core.Mq.Stream.Codec`), Kafka `:kafka_publish_failed` с
  `detail: :empty_body` и коды брокера, которыми отвергается запись (`CORRUPT_MESSAGE`,
  `MESSAGE_TOO_LARGE`) — это `:record`. Если ошибка encode случилась в середине пачки,
  а публикация закодированного префикса упала, возвращается ошибка writer'а: префикс
  важнее. Контракт `Core.Mq.Writer` класс не знает.

  ## Трассировка

  По semantic conventions (`Core.Otel.Messaging`): на каждое сообщение —
  `"create <topic>"` с родителем из `record.headers`, то есть из контекста команды,
  записавшей строку; на отправку пачки — `"send …"` со **ссылками** на контексты
  создания. Контекст create-span'а уходит в заголовки сообщения, поэтому обработчик
  становится потомком создания своего сообщения, а не всего батча.

  Транспортный `traceparent` — единственное, что доставка добавляет к заголовкам
  **сообщения**; `to_message/1` при этом остаётся чистым преобразованием записи
  и заголовков не трогает.
  """

  @behaviour Core.Outbox.Delivery

  alias Core.Error
  alias Core.Mq
  alias Core.Mq.Message
  alias Core.Otel
  alias Core.Outbox
  alias Core.Outbox.Delivery.Failure
  alias Core.Outbox.Record
  alias Core.Result

  require Error

  # Коды writer'а, которыми он отвергает саму запись, а не транспорт.
  @unsendable_codes [:invalid_body, :invalid_key, :invalid_headers, :encode_failed]

  # Коды Kafka, которыми брокер отвергает саму запись как неотправляемую:
  # CORRUPT_MESSAGE = 2, MESSAGE_TOO_LARGE = 10. Повтор такой записи бесполезен —
  # очередь обязана довести её до `:failed` по `max_attempts`. `:brod` отдаёт коды
  # атомами (`kpro_schema:ec/1`), другие адаптеры — числами.
  @record_kafka_error_codes [2, 10, :corrupt_message, :message_too_large]

  defstruct [:writer_module, :writer]

  @type t :: %__MODULE__{
          writer_module: module(),
          writer: term()
        }

  @doc "Создать delivery. `writer_module` реализует `Mq.Writer`."
  @spec new(module(), term()) :: t()

  def new(writer_module, writer) when is_atom(writer_module) do
    %__MODULE__{writer_module: writer_module, writer: writer}
  end

  @doc "Опубликовать запись outbox через MQ writer."
  @impl true
  @spec publish(t(), Record.t()) :: Result.unit(Failure.t())

  def publish(%__MODULE__{} = delivery, %Record{} = record) do
    case publish_many(delivery, [record]) do
      :ok -> :ok
      {:error, _index, %Failure{} = failure} -> {:error, failure}
    end
  end

  @doc "Опубликовать записи по порядку; стоп на первой ошибке."
  @impl true
  @spec publish_many(t(), [Record.t()]) :: :ok | {:error, non_neg_integer(), Failure.t()}

  def publish_many(%__MODULE__{} = delivery, records) when is_list(records) do
    case encode_messages(records, 0, []) do
      {:ok, encoded} ->
        send_batch(delivery, encoded, &publish_result/1)

      {:error, index, %Error{} = error, encoded} ->
        publish_prefix(delivery, encoded, index, error)
    end
  end

  @doc "Record → MQ Message."
  @spec to_message(Record.t()) :: Result.t(Message.t())

  def to_message(%Record{} = record) do
    with {:ok, topic} <- Mq.Topic.new(Outbox.Topic.value(record.topic)),
         {:ok, key} <- Mq.Key.new(Outbox.Key.value(record.key)),
         {:ok, body} <- encode_body(record.payload),
         do: Message.new(topic, headers(record), body, key)
  end

  # ---

  # Каждое сообщение получает create-span: его контекст уходит в заголовки, а сам
  # контекст возвращается наверх — send-span обязан на него сослаться.
  defp encode_messages([], _index, acc), do: {:ok, Enum.reverse(acc)}

  defp encode_messages([record | rest], index, acc) do
    case to_message(record) do
      {:ok, message} ->
        encode_messages(rest, index + 1, [create_span(record, message) | acc])

      {:error, %Error{} = error} ->
        {:error, index, error, Enum.reverse(acc)}
    end
  end

  defp create_span(%Record{} = record, %Message{} = message) do
    destination = Outbox.Topic.value(record.topic)
    message_id = Outbox.Key.value(record.key)

    {headers, span_ctx} = Otel.Messaging.create(message.headers, destination, message_id)

    {%{message | headers: headers}, span_ctx}
  end

  # Пустая пачка — это провал encode на первой же записи: писателя звать нечем
  # и не за чем, span отправки открывать не над чем.
  defp send_batch(_delivery, [], on_result), do: on_result.(:ok)

  defp send_batch(delivery, encoded, on_result) do
    {messages, links} = Enum.unzip(encoded)
    put_many = fn -> delivery.writer_module.put_many(delivery.writer, messages) end

    Otel.Messaging.send(
      destination(messages),
      length(messages),
      links,
      fn -> on_result.(put_many.()) end,
      operation_name: "publish"
    )
  end

  # Пачка поллера собирается по нескольким топикам: имя span'а квалифицируется
  # назначением, только когда оно у всей пачки одно (`{operation} {destination}`).
  defp destination(messages) do
    case Enum.uniq(Enum.map(messages, &Mq.Topic.value(&1.topic))) do
      [destination] -> destination
      _many -> nil
    end
  end

  defp publish_result(:ok), do: :ok

  defp publish_result({:error, index, %Error{} = error}) do
    Otel.record_error(error)
    {:error, index, %Failure{class: classify(error), error: error}}
  end

  # Ошибка encode — отказ записи независимо от кода.
  defp record_failure(index, %Error{} = error) do
    Otel.record_error(error)
    {:error, index, %Failure{class: :record, error: error}}
  end

  # Writer отвергает неотправляемую запись теми же кодами, что и конверт: для outbox
  # это record-отказ, а не отказ транспорта.
  defp classify(%Error{code: code}) when code in @unsendable_codes, do: :record
  defp classify(%Error{code: :kafka_publish_failed, detail: :empty_body}), do: :record

  defp classify(%Error{code: :kafka_publish_failed, detail: {:error_code, code}})
       when code in @record_kafka_error_codes,
       do: :record

  defp classify(%Error{}), do: :transport

  # Вызывающий (`Outbox.Poller`) считает всё до индекса опубликованным. Если вернуть
  # индекс ошибки encode, не опубликовав закодированный префикс, эти записи будут
  # помечены `published`, хотя writer не вызывался вовсе.
  defp publish_prefix(delivery, encoded, index, %Error{} = error) do
    send_batch(delivery, encoded, fn
      :ok ->
        record_failure(index, error)

      {:error, failed, %Error{} = publish_error} ->
        publish_result({:error, failed, publish_error})
    end)
  end

  defp headers(%Record{headers: headers}) when is_map(headers), do: headers
  defp headers(%Record{headers: nil}), do: %{}

  defp encode_body(payload) do
    case Jason.encode(payload) do
      {:ok, body} ->
        {:ok, body}

      {:error, reason} ->
        {:error,
         Error.app(
           code: :encode_payload_failed,
           ns: :outbox,
           message: "Не удалось закодировать payload outbox",
           detail: reason
         )}
    end
  end
end
