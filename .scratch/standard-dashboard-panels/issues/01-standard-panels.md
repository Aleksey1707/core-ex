# 01: Панели-метки штатных дашбордов

**What to build:** `Core.PromEx.Dashboards.render/2` отдаёт «OTP Major Version» без преобразований
(метки `version` у метрики нет, значение — сама OTP-версия), а панели, выбирающие поле по метке,
получают `labelsToFields`: «Application Name», «Application Version», «Application Modules Loaded»,
«Application Git SHA», «Application Git Author» и «Server URL». Golden-выгрузки `application`,
`beam`, `phoenix` совпадают с рендером. Спека: `.scratch/standard-dashboard-panels/spec.md`.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] «OTP Major Version» рендерится без `transformations`
- [x] Пять панелей `application` несут `labelsToFields`
- [x] «Server URL» на `phoenix` несёт `labelsToFields`
- [x] Существующий `labelsToFields` шаблона не дублируется («Server Endpoint»)
- [x] Остальные панели без полей-меток преобразований не получают
- [x] Golden-выгрузки `application`, `beam`, `phoenix` обновлены
- [x] CHANGELOG: пункт «Не выпущено» о штатных дашбордах дополнен
- [x] Проверки зелёные: format, compile, test (3962), credo, dialyzer, consumer-check,
      reference-check, xref; `mix hex.audit` падает на предсуществующем advisory `mint 1.11.0`
      базы `origin/master` — к правке не относится
