# 09: Тема 19 — тесты

**What to build:** Нормы выбора case-модуля, `async: false`, уборки, фикстур, round-trip кодеков,
golden-событий, тестов проекций, outbox-дублёра и тестов с процессами сверены с кодом тестовой
обвязки, ADR-0082 и соседними темами; протухшие имена и обещания проверок устранены.

**Blocked by:** 01

**Status:** resolved

- [x] Названные case-модули, хелперы и тестовые дублёры существуют и называются так же, как в
  `test/support` (09-08).
- [x] Требования к `async: false`, sandbox и уборке не противоречат теме 17 и фактическому
  поведению (09-09).
- [x] Golden-фикстуры и тест совместимости событий сверены с темой 14 и кодеком (09-10).
- [x] Нормы тестов проекций и outbox-дублёра не дублируют темы 22 и 14 (09-11); коллизия
  конфигурации очереди с app/14 устранена (09-07).
- [x] Находки — в `## Findings`; спорного нет; правка app-яруса — в `## CHANGELOG`.
- [x] `make rules-check` зелёный.

## Findings

Строки — на момент находки, до правки.

| ID | Файл:строка | Класс | Серьёзность | Статус |
|---|---|---|---|---|
| 09-01 | `docs/rules/19-testing.md:37` | протухший факт: `<Aggregate>.new` не генерируется `Core.Es.Aggregate` и не объявлен в своде; пример заменён на `struct(Agg, id: id)` и `Event.Mod.new` (`11-domain.md`, «Event-sourced») | низкая | починено |
| 09-02 | `docs/rules/19-testing.md:165` | «Проверяется» с проверкой не того: провалы `Core.Es.Event.TagsCase` — провал теста, а не сборки; следующий абзац говорит, что сборка кодека теги не сверяет. «валят сборку» → «валят тест» | низкая | починено |
| 09-03 | `docs/rules/19-testing.md:176-177` | дубль нормы между ярусами: заморозка списка исключений `TagsCase` повторена в main и app/19; в main оставлен указатель на `deps/core/docs/rules/app/19-testing.md`, «Ратчеты» | низкая | починено |
| 09-04 | `docs/rules/19-testing.md:474` | «Проверяется» с проверкой не того: провалы `Core.Enum.DocsCase` — провал теста, а не сборки. «валят сборку» → «валят тест» | низкая | починено |
| 09-05 | `docs/rules/19-testing.md:632-634` | протухший факт: `Core.Outbox.Test.Reactor` ставит `$callers = [владелец]`, поэтому не пример процесса «вне `$callers`» для `allow/2`; реактор перенесён в примеры `$callers`, из списка вне `$callers` убран (ср. «Доставка outbox», `$callers`) | низкая | починено |
| 09-06 | `docs/rules/19-testing.md:727` | протухший факт: пример результата usecase `{:accepted, id, version}` без `{:ok, ...}`; форма контракта — `{:ok, {:accepted, id, version}}` (`deps/core/docs/rules/app/10-architecture.md`, «Usecases») | низкая | починено |
| 09-07 | `docs/rules/app/19-testing.md:310-311`, `app/19-testing.md:333-335` | коллизия норм с `deps/core/docs/rules/app/14-events-outbox.md`, «Конфигурация»: пример в `config/runtime.exs` вычислял `enabled` из `OUTBOX_ENABLED`, хотя в `:test` runtime-блок очереди пропускается, а `config/test.exs` задаёт `enabled: false`; пример приведён к app/14 | низкая | починено |
| 09-08 | `docs/rules/19-testing.md:10-24`, `docs/rules/app/19-testing.md:12-21` | сверка имён: `Core.DataCase`, `Core.TestRepo`, `Core.CodecFixture.*`, `Core.*Fixture`, `Core.MqFake`, `Core.*Contract`, `Core.OtelFixture.attach/0`, `Core.Es.EventCompatCase`, `Core.Es.ProjectionCase`, `Core.Repo.ConstraintErrorsCase`, `Core.Enum.DocsCase`, `Core.Labels.CompletenessCase`, `Core.Web.ApiSpecCase`, `Core.Es.Event.TagsCase`, `Core.Es.Personal.KeyStoreCase`, `Core.Es.Aggregate.Test.given/3`, `Core.Es.Store.Test.events!/2`, `Core.Es.Personal.Test.destroyed/2` и `key_destroyed/2`, `Core.Es.Projection.Test.run_until_idle/2` и `with_rebuilding/2`, `Core.Outbox.Test.drain/2`, `settle/2`, `dead_letters/1`, `DeadLetter`, `Reactor`, `Core.Clock.Test.*` существуют и названы как в `test/support` и `lib` | — | не дефект |
| 09-09 | `docs/rules/19-testing.md:26-33`, `19-testing.md:48-76`, `19-testing.md:656-671`; `docs/rules/app/19-testing.md:23-45` | сверка: три причины `async: false`, уборка, `unboxed_run/2`, `mode(:auto)` и `on_exit` совпадают с `Core.DataCase` (`start_owner! shared: not async`) и `17-otp-concurrency.md`, «Тесты» | — | не дефект |
| 09-10 | `docs/rules/19-testing.md:132-158`; `docs/rules/14-events-outbox.md:169-301` | сверка: `Core.Es.EventCompatCase` (опции `aggregate:` / `event_codec:`, фикстуры, `upcasts:`, destroyed и ПДн) и golden-фикстуры совпадают с темой 14 и кодеком; собственный case запрещён app/19 | — | не дефект |
| 09-11 | `docs/rules/19-testing.md:306-468`, `19-testing.md:702-741`; `docs/rules/app/19-testing.md:300-341` | сверка: тесты проекций (`ProjectionCase`, `run_until_idle`, `with_rebuilding`) и outbox-дублёра (`drain`, `Reactor`, `settle`, `dead_letters`) не повторяют нормы тем 22 и 14, а ссылаются на них; конфигурационная коллизия — 09-07 | — | не дефект |
| 09-12 | `docs/rules/app/18-migrations.md:54` ↔ `docs/rules/app/19-testing.md:188` | битая цепочка: app/18 требует ратчет миграций, «различающий обе легальные формы», и ссылается на `19-testing.md`; app/19 называет норму и ссылается обратно на app/18, описания ратчета и двух форм нет ни там, ни там. Правка app/18 — тикет 16 | низкая | отдельный заход |

## CHANGELOG

Правка app-яруса (`docs/rules/app/19-testing.md`) — пункт в «Не выпущено», раздел «Новое»:

```markdown
- **Уточнение в `app/19-testing.md`: конфигурация очереди outbox в тестах.** Пример приведён к
  `deps/core/docs/rules/app/14-events-outbox.md`, «Конфигурация»: в `:test` runtime-блок очереди
  пропускается, а `config/test.exs` задаёт `enabled: false`; выключать очередь вычислением из
  `OUTBOX_ENABLED` в `config/runtime.exs` не нужно. Правка кода потребителя не требуется.
```

## Answer

Тема 19 сверена в обоих ярусах с кодом тестовой обвязки, ADR-0082, ADR-0080, ADR-0010, ADR-0078 и
темами 13, 14, 17, 22, 23.

- **Case-модули и дублёры.** Все названные `Core.*Case`, `Core.DataCase`, `Core.TestRepo`,
  `Core.CodecFixture.*`, `Core.*Fixture`, `Core.MqFake`, `Core.*Contract`, `Core.OtelFixture`,
  `Core.Es.Aggregate.Test`, `Core.Es.Store.Test`, `Core.Es.Personal.Test`,
  `Core.Es.Projection.Test`, `Core.Outbox.Test` и `Core.Clock.Test` существуют; имена и пути
  тестов совпадают с `test/support`, `lib` и `test/test_helper.exs` (09-08).
- **`async: false`, sandbox, уборка.** Три причины и уборка совпадают с `Core.DataCase`
  (`start_owner!(shared: not tags[:async])`) и темой 17; гонки транзакций идут через
  `unboxed_run/2`, дерево проекций — `mode(:auto)` с возвратом `:manual` (09-09).
- **Golden-события.** `Core.Es.EventCompatCase` проверяет фикстуры, `upcasts:`, destroyed и ПДн
  ровно так, как описано в 14 и кодеке; `Core.Es.ProjectionCase` грузит текущие теги тем же шагом
  хранилища (09-10).
- **Проекции и outbox.** Тесты проекций и дублёр доставки не переписывают нормы 22 и 14, а
  ссылаются на них; конфигурация очереди в app/19 приведена к app/14 (09-07, 09-11).
- **Исправлено.** Протухший пример `<Aggregate>.new` (09-01), «валят сборку» у `TagsCase` и
  `Enum.DocsCase` (09-02, 09-04), дубль заморозки списка исключений (09-03), пример реактора в
  списке процессов вне `$callers` (09-05), форма результата usecase в примере outbox (09-06).
- **Отдельный заход.** Цикл app/18 ↔ app/19 вокруг ратчета миграций (09-12); правка
  `docs/rules/app/18-migrations.md` — в тикете 16 этой волны.
- **Проверки.** `make rules-check`: 26 файлов, нарушений нет. Код и тесты не менялись;
  `CHANGELOG.md` не менялся — готовый пункт в `## CHANGELOG`.
