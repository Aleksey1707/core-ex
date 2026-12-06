# 18: `AGENTS.md` и `docs/agents/**` — нейтральность и актуальность

**What to build:** Входная инструкция и процессные документы для агентов нейтральны: нет имён
инструментов, их путей и файлов; команды совпадают с Makefile; указатели на свод, ADR, трекер и
скиллы живы; правила потребителя остаются обезличенными.

**Blocked by:** 01

**Status:** resolved

- [x] В `AGENTS.md` и `docs/agents/**` нет `CLAUDE.md`, `.claude/`, Cursor, Copilot и других вендор-путей, кроме разрешённого шима в разделе доставки (правила, не ADR).
- [x] Таблица команд и порядок `make` совпадают с Makefile и `.pre-commit-config.yaml`.
- [x] Указатели `issue-tracker`, `triage-labels`, `domain`, `release-check`, `parallel-implement` живы и не пересказывают нормы.
- [x] Требование обезличивания потребителей не ослаблено и не продублировано в трёх местах.
- [x] Находки — в `## Findings`, спорное — в `## Decisions`.
- [x] `make rules-check` зелёный.

## Findings

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 18-01 | `AGENTS.md:100` | протухший факт | низкая | починено |
| 18-02 | `AGENTS.md:74-75, 186` | дубль нормы | низкая | починено |
| 18-03 | `docs/agents/parallel-implement.md:3-5` | вендор-специфичный путь или файл | средняя | починено |
| 18-04 | `docs/agents/parallel-implement.md:15` | вендор-специфичный путь или файл | средняя | починено |
| 18-05 | `docs/agents/parallel-implement.md:30-31` | вендор-специфичный путь или файл | низкая | починено |
| 18-06 | `docs/agents/triage-labels.md:5` | вендор-специфичный путь или файл | низкая | починено |
| 18-07 | `docs/agents/issue-tracker.md:12` | дубль нормы | низкая | починено |
| 18-08 | `docs/agents/domain.md:11` | дубль нормы | низкая | починено |
| 18-09 | `docs/agents/release-check.md:18-19` | дубль нормы | низкая | починено |
| 18-10 | `docs/agents/parallel-implement.md:41,45` | протухший факт | низкая | починено |

Строки — на момент аудита, до правки.

## Decisions

Спорных находок нет.

## Answer

Сделано:

- `AGENTS.md`: убран дубль описания доставки из «Правила проекта» — канон остался один, в
  «Agent skills»; шим `.claude/skills` назван относительным симлинком; база CHANGELOG —
  последний выпуск `## 0.18.0`.
- `docs/agents/parallel-implement.md`: сняты `mattpocock-skills`, `disable-model-invocation` и
  `Agent` с `isolation: "worktree"`; запуск описан как «субагенты в worktree», имена скиллов —
  `tdd` / `code-review`; `develop` заменён на основную ветку. Reset, `.env`, `DOCKER=true`,
  `SKIP=mix-test`, `MIX_TEST_PARTITION`, заметки и порядок слияния сохранены.
- `docs/agents/triage-labels.md`: колонка ролей больше не называет внешний пакет скиллов.
- `docs/agents/issue-tracker.md`, `domain.md`, `release-check.md`: обезличивание потребителей
  осталось нормой `AGENTS.md`, «Потребители — обезличенно»; повторы деталей заменены указателем.

Проверено:

- таблица шагов и порядок `make` совпадают с `Makefile` (`default`) и комментарием
  `.pre-commit-config.yaml`; команды `release`, `release-check`, `infra-*`, `test-*` существуют;
- все пять указателей `docs/agents/*.md` на месте, ссылки внутри них живые;
- описание доставки в `AGENTS.md` не противоречит `docs/rules/00-index.md`, «Доставка: скиллы»;
- в `AGENTS.md` и `docs/agents/**` нет вендор-имён, кроме разрешённого шима `.claude/skills`.

`make rules-check` — `rules-check: 26 файлов, нарушений нет`.
`mix test test/scripts/rules_lint_test.exs` — 24 passed.

Коммит: HEAD ветки `rules-18`, сообщение — `agents: neutralise process docs and refresh facts`.
