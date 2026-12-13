# Панели-метки штатных дашбордов

Status: ready-for-agent

## Problem Statement

Штатные дашборды PromEx, которые core выгружает через `standard/0` и `mix core.dashboards.export`,
в Grafana не показывают значения у stat-панелей, читающих метку: «OTP Major Version» на `beam`,
пять панелей `application` («Application Name», «Application Version», «Application Modules
Loaded», «Application Git SHA», «Application Git Author») и «Server URL» на `phoenix`.

Причина — расхождение панели с тем, что отдаёт Prometheus. `beam_system_version_info` не несёт
метку `version`: OTP-версия — значение метрики. Панели `application` и «Server URL» запрашивают
`format: table` и выбирают поле по метке (`options.reduceOptions.fields: "/^name$/"`), но `table`
работает только в table-панели, а `labelsToFields` у них нет — полей-меток не возникает.

## Solution

- Убрать правку панели «OTP Major Version»: `labelsToFields` + `filterFieldsByName` на серию без
  меток оставляет панель без данных. Панель рендерится как в шаблоне PromEx.
- Выдать `labelsToFields` панелям, которые выбирают поле по метке: пяти панелям `application`
  и «Server URL» на `phoenix`.
- Golden-выгрузки `application`, `beam`, `phoenix` обновляются; тесты фиксируют поведение каждой
  группы.

## Implementation Decisions

- Список панелей фиксирован по заголовкам, как у существующих правок (`@phoenix_http_panels`,
  `@oban_poll_interval`): дрейф шаблона PromEx ловят golden-выгрузки.
- `labelsToFields` добавляется, только если его ещё нет: повторный рендер идемпотентен, чужие
  преобразования панели не теряются (проверяется панелью «Server Endpoint» из шаблона).
- Публичный API не меняется: правки живут в приватном pipeline `standard_fixes/3`.
- Дашборды приложения (например, `infra`) вне core: правка PromQL в них — в репозитории
  приложения, не здесь.

## Testing Decisions

Шов — существующий публичный `Core.PromEx.Dashboards.render/2` и golden-выгрузки
`test/core/prom_ex/dashboards_standard_test.exs`.

- «OTP Major Version» не несёт `transformations`;
- пять панелей `application` и «Server URL» несут `labelsToFields`; панели без полей-меток
  (`Application Uptime`, сводки и счётчики) преобразований не получают;
- «Server Endpoint» и «Server Port» несут `labelsToFields` из шаблона PromEx, рендер его не
  дублирует;
- golden совпадают с рендером;
- `make` зелёный.

## Out of Scope

- Переэкспорт у потребителя после того, как коммит станет доступен сборке: bump `:core`,
  `mix core.dashboards.export`, правка дашборда приложения.
- Живая Grafana и визуальная приёмка.
- Версия и выпуск.

## Further Notes

- Ограничение Grafana: `Format: table` работает только в table-панели — источник расхождения.
- Правка появилась в невыпущенной волне штатных дашбордов, поэтому CHANGELOG дополняет
  существующий пункт «Не выпущено», нового не заводит.
