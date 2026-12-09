# 01: Плейсхолдеры Project и ProjectApp

**What to build:** Потребительский свод, примеры и линтер используют `Project`, `:project`, `ProjectApp`, `ProjectWeb`, `ProjectIngest`, `ProjectTest`. `ProjectApp` остаётся независимым композиционным корнем, bounded contexts — независимыми top-level Boundary. Реальные приложения не переименовываются.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] Активные потребительские документы и примеры не используют плейсхолдеры `MyApp` / `MyAppApp`.
- [ ] `ProjectApp` — независимая граница корня; `Project` не является Boundary и не требует `top_level?: true` на контекстах.
- [ ] `ProjectApp` распознаётся `entry-query` по существующему суффиксу `App`; обновлён словарь допустимых корней и его тесты.
- [ ] CHANGELOG содержит соответствие старых и новых плейсхолдеров и явно не требует переименования модулей потребителя.
- [ ] `make` зелёный.
