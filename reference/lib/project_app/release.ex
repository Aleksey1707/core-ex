defmodule ProjectApp.Release do
  @moduledoc """
  Задачи релиза reference-приложения: только делегаты библиотечным задачам.

  Своего `Ecto.Migrator` и SQL здесь нет: схема библиотечных таблиц остаётся одной копией
  в `Core.*.Migration`, а порядок и транзакции — в `Core.Release` и `Core.*.Release`.
  """

  @app :project_app

  @doc "Накатить все невыполненные миграции репозиториев из `:ecto_repos`."
  @spec migrate() :: :ok

  def migrate, do: Core.Release.migrate(@app)

  @doc "Откатить миграции репозитория до `version` включительно."
  @spec rollback(pos_integer()) :: :ok

  def rollback(version), do: Core.Release.rollback(@app, Project.Infra.DAO, version)

  @doc "Вернуть `:failed`-записи outbox в очередь."
  @spec outbox_requeue(:all | [Core.Outbox.ID.t()]) :: :ok

  def outbox_requeue(target) do
    Application.load(@app)
    Core.Outbox.Release.requeue(target)
  end

  @doc "Переопубликовать события окна после восстановления базы."
  @spec outbox_republish_since(DateTime.t()) :: :ok

  def outbox_republish_since(%DateTime{} = since),
    do: Core.Outbox.Release.republish_since(@app, since)

  @doc "Вернуть записи DLQ в обработку."
  @spec dlq_requeue(Core.Mq.Dlq.target()) :: :ok

  def dlq_requeue(target) do
    Application.load(@app)
    Core.Mq.Dlq.Release.requeue(Project.Infra.DAO, target)
  end
end
