---
name: personal-data
description: "Свод правил персональных данных (ПДн) библиотеки Core и приложения на ней: разметка Prim personal: true (флаг всех Prim-обёрток, __domain_personal__/0, независим от sensitive:), ПДн-место в нагрузке события и Core.Es.Personal.Plan, маркеры и $pd, скрытие значения в inspect/1 и detail отказа new по всей cause-цепочке, наследование в Prim.Compose и CompileError при понижении, read-путь Core.View и Redump для персонального Prim открыт, Core.Codec.load_composite/3 редактирует ошибку базы по флагу композита; резерв ключа из ПДн (use Core.Es.KeyReservation, personal: true: индекс вместо значения, ArgumentError на персональном Prim у модуля без флага, снятие :release в транзакции уничтожения, идентификатор из ключа из ПДн MUST NOT); порт хранилища ключей и KEK, destroy_key/3, разбор %Destroyed{} в evolve/decide/project, golden-фикстуры; подписчик того же приложения — Core.Es.Event.Message.load/2 (расшифровка $pd пачкой, исходы from_message: повтор, DLQ, %Destroyed{}); у приложения — извлечённое ПДн-значение не в raise, Logger.* и атрибуты span'а, интеграция (тот же идентификатор субъекта при перекладывании ПДн, {:skip, _} на уничтоженном значении, ПДн в интеграционном событии SHOULD NOT). Использовать при заведении Prim с ПДн, ПДн-месте в нагрузке события, переводе ПДн с sensitive: на personal:, правке редакции значения Prim в выводе, логе или исключении рядом с ПДн, хранилище ключей и KEK, destroy_key/3, %Destroyed{} в evolve/decide/project, golden-фикстурах, from_message подписчика на события своего приложения, модуле ключа из ПДн."
---

# 23-personal-data.md

Прочитай `docs/rules/23-personal-data.md` целиком перед правкой и следуй ему: свод обязателен,
пересказ по памяти не годится. Нормы приложения той же темы — `docs/rules/app/23-personal-data.md`.

Осознанные отступления от сводов — `docs/rules/DEBT.md`. Сверься с ним, прежде чем
«чинить» найденное несоответствие: часть из них оставлена намеренно.
