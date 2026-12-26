# 05: ADR, CHANGELOG и полная сверка свода

**What to build:** Решения зафиксированы в ADR и доведены до потребителя в `CHANGELOG`: новый ADR о публичном `ReadRepo`, нескольких `ReadRepo` по назначению, общих схеме/`Specs` и допустимом `Resolver`-фасаде; новый ADR или обновление ADR-0037 об отказе от `Boundary` и принятой проверке ревью без расширения `boundary_lint`. В `CHANGELOG` — ломающие изменения с миграцией «было → стало» для обоих блоков. Оставшиеся упоминания `Query`/`Boundary` в своде, глоссарии, документации библиотеки, фикстуре и reference вычищены; полный `make` зелёный.

**Blocked by:** 01 — Публичный ReadRepo, отказ от Query и Resolver подписей; 02 — Общая схема и Specs для нескольких ReadRepo; 03 — Отказ от Boundary и правка bc-index; 04 — Миграция фикстуры-потребителя и reference на новый свод

**Status:** resolved

**Spec:** [Публичный ReadRepo, Resolver без Query и отказ от Boundary](../spec.md) — «Implementation Decisions» и «Further Notes»

- [x] Новый ADR фиксирует: `ReadRepo` — публичный контракт чтения read-модели, `WriteRepo` приватный, `Query` удалён, несколько `ReadRepo` по назначению, запрет `ReadRepo → ReadRepo`, владение схемой/`Specs`, допустимость тонкого `Resolver`-фасада без изменения `Core.Labels`; отмечает, в какой части заменяет ADR-0053, ADR-0061 и ADR-0047, и перечисляет цену/отвергнутые варианты.
- [x] Новый ADR или обновление ADR-0037 фиксирует отказ от `Boundary`: нет зависимости/компилятора/`use Boundary`/`deps`/`exports`/`dirty_xrefs`/`classify_to`/тестовой границы; публичность и направления держат роли и ревью; `boundary_lint` не расширяется; перечислена принятая потеря автоматических проверок и ограничение статического анализа.
- [x] В `CHANGELOG` раздел «Ломающие изменения контракта» содержит пункты для публичного `ReadRepo`/удаления `Query`/`Resolver` и для отказа от `Boundary`, с инструкцией «было → стало»: какие вызовы/модули переименовать, как экспортировать узкий `ReadRepo`, как убрать зависимость, компилятор, `use Boundary`, `deps`/`exports` и сценарии границ.
- [x] В своде, глоссарии, индексах, документации библиотеки, фикстуре и reference не осталось устаревших упоминаний `Query` как слоя чтения и `Boundary` как активной проверки; все упоминания потребителей обезличены.
- [x] Полный `make` зелёный, включая проверки свода, `boundary-check`, `layout-check`, `spec-check`, `compile`, `consumer-check`, `reference-check`, тесты, `credo` и `dialyzer`; проверка CHANGELOG (если есть в пайплайне) проходит.

## Comments

- Заведены ADR-0123 (`docs/adr/0123-public-read-repo-resolver-without-query.md`) о публичном
  `ReadRepo`, удалении `Query`, нескольких `ReadRepo` по назначению, владении схемой/`Specs` и
  тонком `Resolver`-фасаде (заменяет ADR-0053, ADR-0061 и решение ADR-0047 о запросе с `wait:`;
  дополняет ADR-0063, сохраняет ADR-0094) и ADR-0124
  (`docs/adr/0124-drop-boundary-review-enforced-boundaries.md`) об отказе от `Boundary`, принятой
  потере автоматических проверок и неизменности `boundary_lint`. В исторических ADR-0037, 0047,
  0053, 0061, 0063 и 0115 добавлены пометки о замене без переписывания прошлого.
- В `CHANGELOG.md` в «Не выпущено» → «Ломающие изменения контракта» внесены два пункта с
  миграцией «было → стало»: публичный `ReadRepo`/удаление `Query`/`Resolver`/владелец
  `Schema`+`Specs` и отказ от `Boundary`/переход на роли и ревью. Старые записи не удалялись.
- Вычищены устаревшие нормы и глоссарий: `CONTEXT.md` («Bounded context», «Граница контекста»,
  «Common», «Подсистема», «Порт», «Модуль-оглавление»), `docs/rules/app/10-architecture.md`
  (убраны `Boundary`, `use Boundary`, `deps`/`exports`/`dirty_xrefs`/`classify_to`, ссылки на
  ADR-0123/0124), `docs/rules/app/11-domain.md`, `docs/rules/app/13-repos.md`,
  `docs/rules/app/20-agreements.md`, `docs/rules/22-projections.md`; переименован хук в
  `.pre-commit-config.yaml`; тестовый пример резолвера в `test/scripts/boundary_lint_test.exs`
  переведён с `Query` на `Resolver`.
- `rg` по репозиторию (вне `deps`, `_build`, `.scratch`, исторических ADR и старых записей
  `CHANGELOG.md`): `Query` как слой чтения остался только в исторической миграционной таблице
  `docs/rules/app/00-index.md`, описании и тестах существующего правила `entry-query` и
  исторических ADR; `Boundary` как активная проверка/обязательный стек отсутствует, `dirty_xrefs`,
  `classify_to` и `use Boundary` в действующих нормах и фикстуре/reference не остались (кроме
  исторической «было» строки миграционной таблицы `00-index.md`). Упоминания
  `entry-read`/`context-use`/`entry-use` — только явные записи, что этих правил нет; новых правил
  в `scripts/boundary_lint.exs` не заведено.
- Проверки: `DOCKER=true MIX_TEST_PARTITION=5 make` — все шаги зелёные (`boundary-check`,
  `rules-check`, `layout-check`, `spec-check`, `format-check`, `compile`,
  `compile-no-optional`, `consumer-check` — 143 предупреждения, лишних нет, `deps-clean`, `xref`,
  `dialyzer`, `test`, `reference-check` — 65 тестов и runtime-приёмка, `credo`, `audit`).
  `elixir scripts/changelog_lint.exs` на staged `docs/rules/app/**` и `CHANGELOG.md` — зелёный.
  Коммит один, в ветке `ticket/05-adr-changelog-integration`; заметки — в
  `.scratch/public-read-repo-no-boundary/notes/05.md`.
- Review-исправления: уточнена механика общей read-схемы (`use Ecto.Schema` без `view:`,
  `to_view/1` и `dump_id/1` у `ReadRepo.Pg`), убраны ревью-упоминания из `Проверяется:` и
  дублирование норм между app-сводом, добавлен пример «плохо/хорошо» резолвера, исправлена
  миграционная таблица, фикстура отличает отсутствующую запись от `name: nil`, read-схемы
  reference перенесены к владельцу read-модели (`<ReadModel>.Schema`), уточнено исключение
  вложенной схемы. Переименование хука `Boundary:` → `boundary_lint:` оставлено как вычистка
  устаревшего имени, а не новая проверка.
