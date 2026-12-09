defmodule Core.Outbox.Migration do
  @moduledoc """
  DDL таблицы `outbox` — для миграции приложения-потребителя.

  Потребитель заводит миграцию со своим timestamp и делегирует DDL сюда:

      defmodule Project.Infra.DAO.Migrations.CreateOutbox do
        use Ecto.Migration

        defdelegate up, to: Core.Outbox.Migration
        defdelegate down, to: Core.Outbox.Migration
      end

  Так DDL остаётся одной копией: миграция самой библиотеки (`priv/repo/migrations`)
  делегирует сюда же, поэтому у потребителя накатывается ровно та схема, против которой
  гоняются её тесты, а изменение схемы приезжает с обновлением зависимости.

  Схлопнутая версия цепочки миграций: базовая таблица, токен аренды (`lease_id`, fencing
  для `save_results`) и индексы очереди с tiebreaker по `id`. `created_at` ставится на
  каждое событие отдельно и может совпасть в пределах микросекунды — пара `(created_at, id)`
  (id — UUIDv7, монотонен в пределах ноды) задаёт полный порядок доставки.

  Колонки и состав индексов — контракт (`14-events-outbox.md`, «Запросы очереди — только
  по индексу»); имена индексов — нет.
  """

  use Ecto.Migration

  @doc "Создать таблицу очереди и её индексы."
  @spec up() :: :ok

  def up do
    create table(:outbox, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :topic, :string, null: false
      add :key, :string, null: false
      add :name, :string, null: false
      add :payload, :map, null: false, default: %{}
      add :status, :string, null: false
      add :attempts, :integer, null: false, default: 0
      add :locked_until, :utc_datetime_usec
      add :lease_id, :binary_id
      add :errors, :jsonb, null: false, default: fragment("'[]'::jsonb")
      add :headers, :map
      add :created_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec
      add :published_at, :utc_datetime_usec
    end

    create index(:outbox, [:created_at, :id],
             name: :ix_outbox_new_ordered,
             where: "status = 'new'"
           )

    create index(:outbox, [:topic, :created_at, :id],
             name: :ix_outbox_new_topic_ordered,
             where: "status = 'new'"
           )

    create index(:outbox, [:locked_until, :created_at, :id],
             name: :ix_outbox_in_work_ordered,
             where: "status = 'in_work'"
           )

    create index(:outbox, [:topic, :locked_until, :created_at, :id],
             name: :ix_outbox_in_work_topic_ordered,
             where: "status = 'in_work'"
           )

    create index(:outbox, [:published_at],
             name: :ix_outbox_published,
             where: "status = 'published'"
           )

    # `:failed` копятся до разбора оператором (`Cleaner` их не трогает), а читают их
    # gauge очереди, `oldest_age_seconds/1` и `requeue_failed/2`. Без частичного индекса
    # каждый такой запрос — seq scan всей таблицы ради почти всегда пустого ответа.
    create index(:outbox, [:created_at, :id],
             name: :ix_outbox_failed,
             where: "status = 'failed'"
           )

    :ok
  end

  @doc "Удалить таблицу очереди; индексы уходят вместе с ней."
  @spec down() :: :ok

  def down do
    drop table(:outbox)

    :ok
  end
end
