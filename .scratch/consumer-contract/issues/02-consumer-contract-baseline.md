# 02: Базовые исправления контракта потребителя

**What to build:** Пример outbox содержит системную фабрику контекста. Декларации контекста и пример PromEx поддерживают `dlq_readers:`. Проверка Secret явно условна. Проверка выпуска требует сверять новые DDL-изменения библиотеки с миграциями приложения.

**Blocked by:** 01 — Плейсхолдеры Project и ProjectApp

**Status:** resolved

- [x] Пример outbox передаёт `context_factory` системной фабрики приложения.
- [x] `<BC>.Supervision` объявляет `dlq_readers/0` при использовании соответствующего провайдера; пример `Core.Mq.PromEx` содержит `dlq_readers:`.
- [x] README и app-свод одинаково описывают, когда вызывается `Core.Security.Secret.ensure_configured!/0`.
- [x] Проверка выпуска содержит обязательный шаг сверки новых DDL-изменений библиотеки с делегирующими и аддитивными миграциями приложения.
- [x] Правки app-свода и CHANGELOG находятся в одном коммите.
- [x] `make` зелёный.

## CHANGELOG

### Новое

- **Пример дерева outbox передаёт системную фабрику контекста, а декларации контекста —
  `dlq_readers/0`.** Пример `Core.Outbox.Supervisor` в `README.md` содержит
  `context_factory: &Project.ContextFactory.system/0`: доставка и cleaner собирают контекст от
  системной учётной записи, а не `&Context.new/0` (было: пример без опции → стало: с опцией).
  `<BC>.Supervision` MAY объявлять `dlq_readers/0` — провайдер `dlq_readers:` плагина
  `Core.Mq.PromEx` для DLQ-читателей дерева подписчиков; пример `plugins/0` в `README.md`
  получает `dlq_readers: {ProjectApp.PromEx.Mq, :dlq_readers, []}`, и gauge
  `mq_dlq_reader_pending` строится без собственной склейки списка у приложения. Нормы —
  `docs/rules/app/17-otp-concurrency.md`, «Объявления контекста»,
  `docs/rules/app/21-observability.md`, «Метрики».

- **Проверка `Core.Security.Secret.ensure_configured!/0` описана как условная.** `README.md` и
  `docs/rules/app/10-architecture.md` одинаково говорят: ключ и проверка — только приложению,
  использующему `Core.Security.Secret`; приложение без него секрет не настраивает и проверку не
  зовёт (было: вызов безусловной строкой в примере `start/2` → стало: под комментарием условия).
  Правка кода потребителя не требуется.

## Answer

- `README.md`: в пример дерева `Core.Outbox.Supervisor` добавлена
  `context_factory: &Project.ContextFactory.system/0`; в `plugins/0` добавлен провайдер
  `dlq_readers:`; блок `config :core, Core.Security.Secret` и пример `start/2` называют проверку
  условной — под комментарием «только приложению, использующему `Core.Security.Secret`».
- `docs/rules/app/17-otp-concurrency.md`: `dlq_readers/0` добавлен в таблицу функций
  `<BC>.Supervision`, в перечень обязательных/условных функций, в пример модуля и в правило
  склейки читателей для `Core.Mq.PromEx`; пример компонента теперь перечисляет свои корни в
  `children/0` и `watch_list/0` согласованно.
- `docs/rules/app/00-index.md`: `dlq_readers/0` добавлен в строку списка функций контекста.
- `docs/rules/app/21-observability.md`: `dlq_readers/0` и провайдер `dlq_readers:` добавлены к
  списку провайдеров плагинов.
- `docs/rules/app/10-architecture.md`: «Обязательства перед библиотекой» и пример `start/2`
  описывают Secret той же формулировкой, что README.
- `docs/agents/release-check.md`: добавлен обязательный шаг сверки DDL-изменений библиотеки из
  CHANGELOG «Не выпущено» с делегирующими и аддитивными миграциями приложения; проверка на чистой
  БД и на БД с ожидающей миграцией, команды и ориентиры; обе установки покрывает reference.
- `CHANGELOG.md` не правился: текст пункта выше, сводный внос — merge-агентом/тикетом 12.
- Код библиотеки не менялся: реального дефекта в `dlq_readers/` нет, формы сверены с moduledoc
  `Core.Mq.PromEx` и `Core.PubSub.MqSubscriberReliable.Supervisor`.
