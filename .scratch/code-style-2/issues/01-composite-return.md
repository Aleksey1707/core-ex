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

**Status:** ready-for-agent

- [ ] `docs/rules/20-agreements.md`, «Стиль кодирования»: подраздел «Составной возврат» с
      модальностью MUST, границей («вызов MAY остаться в возврате, только если он — всё
      возвращаемое значение») и примером плохо / хорошо.
- [ ] Reference `Order.Client.Usecases.place/4` и `change_item/4` переписаны; `Order.Process.execute/4`,
      `Order.Projection.awaited/3`, тип результата и порядок вызовов не меняются.
- [ ] Запись в `CHANGELOG.md` (раздел «Не выпущено») тем же коммитом.
- [ ] `make` и `make reference-check` зелёные.

## Answer
