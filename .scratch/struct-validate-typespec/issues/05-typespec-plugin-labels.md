# 05: Отказы `typespec:` в плагине и подписях

**What to build:** автор Codec-плагина по полям получает `CompileError` с именем поля, если
зарегистрировал тип или вариант с `typespec:`: wire такого поля не выводится. Автор подписей видит
`CompileError` с подсказкой `:hidden`, если поле `typespec:` видимое; скрытое поле собирается и в
сведения не выходит. Ссылка `entity: T` на тип с `typespec:` даёт понятный отказ, а не сырой
`FunctionClauseError`.

**Blocked by:** 04

**Status:** resolved

- [x] Плагин с `types:` или вариантом `union:`, у которого поле (в любой глубине спеки) имеет вид
      `typespec:`, падает `CompileError` с именем поля: «поле без wire: значение невыводимо»; явная
      клауза `Kind.tag/2` остаётся предохранителем.
- [x] Подписи (`use Core.Labels.Fields`): видимое поле `typespec:` — `CompileError` с подсказкой
      `:hidden`; скрытое — собирается и не попадает в `specs/1`.
- [x] `entity: T` из структуры с выводимым wire, где `T` содержит `typespec:`, даёт понятный
      отказ с именами типа и поля: при регистрации плагина и при разборе полей нагрузки события.
- [x] Молчаливые запасные ветки `Meta.Personal`, `Cmd.spec_place?`, `Web.Event`, `Personal.Plan` не
      теряют вид: для `typespec:` они либо верны (ПДн-мест нет), либо недостижимы.
- [x] Тесты в `Core.Codec.PluginTest`, `Core.Codec.PluginVariantsTest`, `Core.Labels.FieldsTest` и
      тест ссылки `entity:` покрывают все отказы и скрытое поле.
