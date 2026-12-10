# 01: Stream-читатель — сохранённый offset или запасной старт

**What to build:** разработчик задаёт `Core.Mq.Stream.Reader` старт `initial_offset: {:stored, :first | :next | :last}`:
читатель продолжает с сохранённого offset, а без него стартует с запасной позиции. Новый курсор инвалидатора кеша
стартует с конца топика (`{:stored, :next}`) и не прогоняет историю, а переподключение продолжает с сохранённого
offset и не теряет сообщения за разрыв. `:stored` остаётся как был — синоним `{:stored, :first}`.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

**Spec:** [Надёжный кеш read-модели в библиотеке](../spec.md) — «`Core.Mq.Stream.Reader`: старт с сохранённого offset
или с конца»

- [ ] `initial_offset:` принимает `{:stored, :first | :next | :last}`; прочая форма — `ArgumentError` в `start_link/1`;
      `:stored` ведёт себя как `{:stored, :first}`.
- [ ] Запасной старт применяется на каждой подписке, пока `query_offset` не находит сохранённого offset; с
      сохранённым — `offset + 1`, в том числе после переподключения.
- [ ] Тесты в `Core.Mq.Stream.ReaderTest` на фейковом соединении: без offset — подписка с запасной позицией; с offset —
      `offset + 1`; переподключение после commit продолжает с сохранённого; `:stored` без offset — `:first`, как прежде.
- [ ] moduledoc читателя: новый режим и окно потери до первого commit.
- [ ] CHANGELOG, «Новое»: режим `{:stored, fallback}`, зачем (курсор, которому история не нужна), `:stored` не меняется.
- [ ] `make compile-no-optional` и `make` зелёные.
