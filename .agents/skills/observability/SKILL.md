---
name: observability
description: "Свод правил наблюдаемости библиотеки Core: разделение метрик (telemetry + PromEx), трейсов (Core.Otel) и логов, метрики event sourcing в Core.Es.PromEx (алерты проекций — в 22-projections.md), зависимость от opentelemetry_api и требование no-op без SDK, словари (Core.Otel.Messaging, Core.Otel.Es, Core.Otel.External), где ставить span и где он запрещён, корневой span пачки проекции и span ожидания проекции await и span команды процесса агрегата execute на call site, запрет контекста трейса в es_events, внешний вызов Core.External.call (исходы ok/timeout/down/rejected/exception, span :client, метрики Core.External.PromEx), атрибуты и record_error, trace_id в metadata логов, baggage, тесты трассировки, рекомендованные алерты подсистем на метриках Core.*.PromEx (outbox, MQ, подписчики и DLQ, workers, кеш, внешние вызовы) с PromQL по именам project_prom_ex_<плагин>_…, отчёт о критической ошибке в службу учёта ошибок (Core.Web.CriticalError: форма события, идентификатор ошибки, когда звать, optional :sentry, contexts.trace), персональные данные в выводе (Prim personal: true, граница — извлечённое значение, запрет ПДн в атрибутах span'а). Использовать при добавлении метрики, span'а или атрибута, при правке PromEx-плагинов Core.*.PromEx, Core.Otel, Core.External и Core.Web.CriticalError, при заведении алертов на подсистемы библиотеки."
---

# 21-observability.md

Прочитай `docs/rules/21-observability.md` целиком перед правкой и следуй ему: свод обязателен,
пересказ по памяти не годится.

Осознанные отступления от сводов — `docs/rules/DEBT.md`. Сверься с ним, прежде чем
«чинить» найденное несоответствие: часть из них оставлена намеренно.
