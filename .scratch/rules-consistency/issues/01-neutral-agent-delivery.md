# 01: Нейтральная доставка для агентов

**What to build:** Свод доставляется агенту без привязки к конкретному инструменту: единственный
вход — `AGENTS.md`, канон скиллов — `.agents/skills`, `.claude/skills` — только симлинк;
вендор-специфичные файлы инструкций запрещены и ловятся `make rules-check`; тексты свода, линтер и
тесты называют только канон. Решение записано в ADR-0106, правка app-яруса — в CHANGELOG.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] 10 скиллов перенесены в `.agents/skills/**` без изменения тела; `description` скиллов `domain` и `personal-data` дополнены по решениям 04-13/04-14; `.claude/skills` — симлинк на канон.
- [x] `CLAUDE.md` и пустой `.cursor/` удалены; `AGENTS.md` — единственный вход, шапка не упоминает прежний симлинк.
- [x] `rules_lint` читает `.agents/skills`, требует симлинк `.claude/skills`, падает на `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md`, `.cursorrules`, `.cursor/rules/*.mdc`, `.github/copilot-instructions.md`, `GEMINI.md`, `.windsurfrules`, `.clinerules`; конфиги инструментов не проверяются.
- [x] Тесты `rules_lint`: положительная фикстура и отрицательный кейс на каждую новую проверку.
- [x] Тексты обновлены: `00-index.md` оба яруса (область, приоритет источников → `AGENTS.md`, нумерация, «Доставка», «Как добавлять правило»), `20-agreements.md` (состав пайплайна), `AGENTS.md` (шапка, «Agent skills»).
- [x] ADR-0106: канон, шим, запрет вендор-файлов, цена (Claude Code до 2.1.277 не читает `AGENTS.md`; старые инструменты настраиваются вне репозитория), отвергнутые варианты; ссылка из правила.
- [x] CHANGELOG «Не выпущено», раздел «Новое» (правка app-яруса); «Ломающие изменения контракта» не требуются.
- [x] `make rules-check` и `mix test test/scripts/rules_lint_test.exs` зелёные.

## Answer

Сделано: 10 скиллов перенесены в `.agents/skills/**` без правок тела; `description` скиллов
`domain` и `personal-data` дополнены по решениям 04-13/04-14;
`CLAUDE.md` удалён, `.claude/skills` — относительный симлинк `../.agents/skills`. `rules_lint`
читает канон, в режиме библиотеки проверяет вход, каталог скиллов и шим, падает на
вендор-специфичных файлах инструкций; в `--consumer` проверка не применяется. Тексты обоих
индексов, `20-agreements.md` и `AGENTS.md` называют только канон; решение — ADR-0106, правка
app-яруса — пункт CHANGELOG «Новое».

Проверки:

- `make rules-check` — `rules-check: 26 файлов, нарушений нет`.
- `mix test test/scripts/rules_lint_test.exs` — 24 passed.

Коммит: HEAD ветки `rules-01`, `rules: deliver the corpus without vendor-specific files`.
