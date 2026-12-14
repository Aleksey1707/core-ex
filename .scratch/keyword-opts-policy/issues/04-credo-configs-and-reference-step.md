# 04: Конфиги Credo и шаг `reference-check`

**What to build:** все три проверки приезжают по существующему пути подключения: конфиг потребителя
над фикстурой, новый конфиг `reference` над reference-приложением и шаг `mix credo --strict
-C reference` в `reference-check`. Единственное нарушение reference фиксируется стартовой записью
`ignore:` — так ратчет демонстрируется на реальном долге.

**Blocked by:** 02 — `StartLinkOpts`; 03 — `UseOpts`: параметры и `ignore:`

**Status:** resolved

- [x] Конфиг `consumer` включает `OptsSchema`, `UseOpts` и `StartLinkOpts` с областью
      `fixtures/consumer/lib`, переопределяя область `lib/`, зашитую в конфиге `default`.
- [x] Конфиг `default` над `lib/` включает все три проверки; нарушений в `lib/` нет либо каждое
      закрыто фиксом или строкой `DEBT.md`.
- [x] Новый конфиг `reference` над `reference/lib` включает все три проверки и содержит стартовую
      запись `ignore:` для порта проверки доступа — единственного известного нарушения.
- [x] `reference-check` дополняется шагом `mix credo --strict -C reference`; нового шага пайплайна
      нет.
- [x] `make credo`, `mix credo --strict -C consumer` и `mix credo --strict -C reference` проходят;
      у reference единственное замечание — стартовая запись `ignore:`, которая ждёт тикета 05.
