# 04: Размещение Prim

**What to build:** Норма размещения Prim в `docs/rules/app/11-domain.md` (раздел «Prim и Enum») и
перевод reference. Prim/Enum по умолчанию — `defmodule` внутри файла владельца; отдельный файл
`<owner>/<prim>.ex` — когда значение нужно за пределами владельца (другой агрегат, read-модель, web,
оглавление контекста) или вложение даёт цикл. Значение без владельца, общее агрегатам контекста, —
`values/` уровня контекста, модуль `<BC>.Values.<Value>`. Общий модуль примитивов (`Project.Prim`,
`<BC>.Prim`) MUST NOT. Reference: `Order.Status` — внутрь `order.ex` до `use Core.Struct`, отдельный
файл удалить, имя модуля сохранить; `Orders.ActorID` → `Orders.Values.ActorID` под `values/`, старый
модуль удалить, алиасы обновить в `Order.Event`, `Cmd.Place`, `Cmd.ChangeItem`,
`Order.Client.Usecases`, тесте `OrderTest`. `Order.ID`, `Order.Item`, `Shipment.Status`,
`Inventory.Item.Status` остаются отдельными. Ядро `docs/rules/11-domain.md` ссылается на app-ярус.

Контекст: `.scratch/code-style-2/spec.md`, «Solution» п. 4, «Implementation Decisions / Размещение
Prim», «User Stories» 22–27.

**Blocked by:** 03

**Status:** resolved

- [x] `docs/rules/app/11-domain.md`, «Prim и Enum»: default — файл владельца; отдельный файл — внешние
      потребители или цикл; `values/` — значение без владельца; `Project.Prim` / `<BC>.Prim` MUST NOT.
- [x] `docs/rules/11-domain.md`: ссылка на app-ярус, дублирование нормы отсутствует.
- [x] Reference `Order.Status` перенесён в `order.ex` до `use Core.Struct`; `status.ex` удалён;
      `Order.Status` / `Status.t()` не изменились.
- [x] Reference `Orders.ActorID` перенесён в `Orders.Values.ActorID` (`values/actor_id.ex`); старый
      файл удалён; алиасы в событии, двух командах, usecase и `order_test.exs` обновлены; модуль не
      входит в `exports` контекста.
- [x] `Order.ID`, `Order.Item`, `Shipment.Status`, `Inventory.Item.Status` остались отдельными.
- [x] Запись в `CHANGELOG.md` тем же коммитом.
- [x] `make` и `make reference-check` зелёные.

## Answer

`docs/rules/app/11-domain.md`, «Prim и Enum»: default — `defmodule` в файле владельца,
отдельный файл — внешний потребитель (включая схему репозитория) или цикл, значение без
владельца — `values/`, общий модуль примитивов MUST NOT. `Order.Status` вложен в `order.ex`
до `use Core.Struct`; `Orders.ActorID` → `Orders.Values.ActorID`, алиасы обновлены.
`Order.ID`, `Order.Item`, `Shipment.Status`, `Inventory.Item.Status` не тронуты. Проверки:
`make`, `make reference-check`. Коммит `f620ecf1`; норма согласована с reference в `79a7ef06`.
