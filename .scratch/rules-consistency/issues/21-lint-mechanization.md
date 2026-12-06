# 21: Линтер — механизация доказанных находок

**What to build:** Повторяющиеся механические находки аудита закрыты проверками: битые ссылки на
файлы свода и ADR, `Проверяется: make X` без цели, другие классы, доказанные реестром. Проверки
живут в существующем шве; проверка, которой нужен git-diff, ставится в pre-commit.

**Blocked by:** 20

**Status:** resolved

- [x] У каждой новой проверки есть находка в `survey.md`, которая её мотивировала; спекулятивных проверок нет.
- [x] Проверки встроены в `scripts/rules_lint.exs` и покрыты фикстурными тестами (положительный и отрицательный кейс).
- [x] Проверка «правка app-яруса без записи в CHANGELOG» реализована там, где виден diff, и не ломает обычный `make rules-check`.
- [x] Новые сообщения называют файл и строку; ложных срабатываний на текущем дереве нет.
- [x] `make rules-check`, `mix test test/scripts/rules_lint_test.exs`, `make consumer-check` зелёные.

## Answer

Класс «битая ссылка» (23 находки) и «Проверяется» (7) дал две механические формы; проверка
app-яруса без CHANGELOG — третья норма, которой нужен diff.

- `scripts/rules_lint.exs`, «живые проверки»:
  - `ADR-000N` и путь `docs/adr/000N-*.md` (в том числе `deps/core/docs/adr/…`) резолвятся в
    `docs/adr/`; проверяются оба яруса, fenced-блоки пропускаются. Мотив — 08-08, где путь ADR
    в app-ярусе не разрешался у потребителя.
  - Параграф `Проверяется:` проверяет названную проверку: `make X` — цель из `Makefile`,
    путь `test/…/*.exs` (и аргумент `mix test`) — существующий файл; app-ярус проверяется только
    для путей `deps/core/…`. Мотивы — 06-05 (`make boundary-check`), 03-03 и 07-13 (пути тестов).
    Смысловые расхождения «проверка не того» (09-02, 09-04, 10-02, 07-11) остаются ревью: линтер
    проверяет существование, а не назначение проверки.
- `scripts/changelog_lint.exs` + local hook `changelog-lint` в `.pre-commit-config.yaml`
  (`language: system`, `pass_filenames: false`, `files: ^docs/rules/app/`): staged
  `docs/rules/app/**` без staged `CHANGELOG.md` — выход 1 со списком файлов. `make rules-check`
  не затронут: проверке нужен индекс git, а не рабочее дерево.
- Тесты: `test/scripts/rules_lint_test.exs` — положительные и отрицательные кейсы ADR, цели
  Makefile и файла теста в обоих ярусах; `test/scripts/changelog_lint_test.exs` — временный
  git-репозиторий: app без CHANGELOG → 1, с CHANGELOG → 0, только основной ярус → 0.

Проверки: `make rules-check` — 26 файлов, нарушений нет; `mix test
test/scripts/rules_lint_test.exs test/scripts/changelog_lint_test.exs` — 34 passed;
`make consumer-check` — ожидаемых предупреждений 141, лишних нет; `pre-commit run changelog-lint`
на staged app-файле — failed с сообщением, с CHANGELOG — passed.

Отклонений нет. Нормы свода не менялись; проверки не требуют новых норм.
