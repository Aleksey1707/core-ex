# 01: Составной возврат

**What to build:** Норма «составной возврат» в `docs/rules/20-agreements.md` и перевод reference
на неё. Результат вызова, входящий в составной литерал возврата вместе с другими значениями, MUST
быть привязан к переменной до сборки литерала; привязка MAY быть `=`-клозой `with`; короткая
`do:`-форма — когда тело помещается. Reference `Order.Client.Usecases.place/4` и `change_item/4`
переводятся на `with {:ok, version} <- ..., awaited = ..., do: {:ok, {awaited, id, version}}`.
Поведение, типы и порядок вызовов не меняются.

Контекст: `.scratch/code-style-2/spec.md`, «Solution» п. 1, «Implementation Decisions / Составной
возврат», «User Stories» 1–4.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] `docs/rules/20-agreements.md`, «Стиль кодирования»: подраздел «Составной возврат» с
      модальностью MUST, границей («вызов MAY остаться в возврате, только если он — всё
      возвращаемое значение») и примером плохо / хорошо.
- [x] Reference `Order.Client.Usecases.place/4` и `change_item/4` переписаны; `Order.Process.execute/4`,
      `Order.Projection.awaited/3`, тип результата и порядок вызовов не меняются.
- [x] Запись в `CHANGELOG.md` (раздел «Не выпущено») тем же коммитом.
- [x] `make` и `make reference-check` зелёные.

## Answer

Норма в `docs/rules/20-agreements.md`, «Стиль кодирования» (подраздел «Составной возврат»);
`Order.Client.Usecases.place/4` и `change_item/4` переведены на `awaited = ...` в `with`.
Поведение, тип результата и порядок вызовов не менялись. Проверки: `make`,
`make reference-check`. Коммит `ec259bc7`; место подраздела уточнено в `79a7ef06`.
