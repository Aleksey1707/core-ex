# 01: Stream-читатель — сохранённый offset или запасной старт

**What to build:** разработчик задаёт `Core.Mq.Stream.Reader` старт `initial_offset: {:stored, :first | :next | :last}`:
читатель продолжает с сохранённого offset, а без него стартует с запасной позиции. Новый курсор инвалидатора кеша
стартует с конца топика (`{:stored, :next}`) и не прогоняет историю, а переподключение продолжает с сохранённого
offset и не теряет сообщения за разрыв. `:stored` остаётся как был — синоним `{:stored, :first}`.

**Blocked by:** None (can start immediately)

**Status:** resolved

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «`Core.Mq.Stream.Reader`: старт с сохранённого offset
или с конца»

- [x] `initial_offset:` принимает `{:stored, :first | :next | :last}`; прочая форма — `ArgumentError` в `start_link/1`;
      `:stored` ведёт себя как `{:stored, :first}`.
- [x] Запасной старт применяется на каждой подписке, пока `query_offset` не находит сохранённого offset; с
      сохранённым — `offset + 1`, в том числе после переподключения.
- [x] Тесты в `Core.Mq.Stream.ReaderTest` на фейковом соединении: без offset — подписка с запасной позицией; с offset —
      `offset + 1`; переподключение после commit продолжает с сохранённого; `:stored` без offset — `:first`, как прежде.
- [x] moduledoc читателя: новый режим и окно потери до первого commit.
- [x] CHANGELOG, «Новое»: режим `{:stored, fallback}`, зачем (курсор, которому история не нужна), `:stored` не меняется.
- [x] `make compile-no-optional` и `make` зелёные.

## Comments

- `initial_offset:` принимает `{:stored, :first | :next | :last}`; `:stored` сведён к `{:stored, :first}`,
  прочая форма отсекается схемой опций (`ArgumentError` в `start_link/1`).
- `resolve_offset/2` при `{:stored, fallback}` отдаёт `offset + 1`, если `query_offset` нашёл сохранённый
  offset, иначе запасную позицию; так работает и на каждой переподписке, пока offset не сохранён.
- Тесты: новый блок `Core.Mq.Stream.ReaderTest` на `StoredConn`/`OffsetStore` (курсор переживает
  перезапуск процесса соединения): запасной старт, `offset + 1`, продолжение после commit, повтор
  запасной позиции на каждой подписке, `:stored` → `:first`, недопустимая форма.
- moduledoc: новый режим и окно потери от старта/переподключения до первого `commit/1`.
- CHANGELOG, «Новое» — пункт про `{:stored, fallback}`.
- `make DOCKER=true MIX_TEST_PARTITION=1` зелёный, включая `compile-no-optional`, dialyzer, credo,
  reference-check; отклонений от тикета нет.
