# 03: Нормативная синтетическая фикстура

**What to build:** Корректная часть фикстуры демонстрирует действующие формы: реестр Codec склеивается из `codec_plugins/0` контекстов, а ES-команда использует правильный транзакционный путь. Устаревшие формы заменены или явно помечены как негативный сценарий.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Оглавление контекста фикстуры объявляет `codec_plugins/0`; центральный реестр склеивает плагины из контекстов и добавляет `Core.Outbox.Codec`.
- [x] ES-команда фикстуры использует `Core.Es.Transact`, `@transact` или процесс агрегата.
- [x] Любая намеренно неверная форма отделена от корректного примера и имеет объяснение.
- [x] Храповик вывода типов и границ не ослаблен.
- [x] `make consumer-check` и полный `make` зелёные.

## Answer

`Consumer.Domain.Sales` объявляет `codec_plugins/0` с прежним составом и порядком плагинов;
`Consumer.Codec.plugins/0` склеивает `[Core.Outbox.Codec | Consumer.Domain.Sales.codec_plugins()]`.
Usecases `Order.place`, `Account.open`, `Account.freeze` и `Itinerary.plan` заменяют
`Core.Helper.Transact.run/3` на `Core.Es.Transact.run/1`; чтение и запись идут
`get_decision`/`get` → `append` в одной функции. `Account.change` и `Account.process` уже были
в правильной форме. README фикстуры больше не называет `Core.Helper.Transact` образцом
транзакции ES-команды и описывает склейку реестра через `codec_plugins/0`. `scenarios/`
остаются вне `lib/` и явно описаны как намеренно ошибочный код, образцом раскладки не служащий.

CHANGELOG не правится: изменена только внутренняя синтетическая фикстура, публичный API
библиотеки и поведение потребителя не меняются.

Проверки: `make consumer-check` — ok, ожидаемых предупреждений 141, лишних нет; полный
`make DOCKER=true` — зелёный (3815 passed, 10 excluded).
