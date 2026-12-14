# 01: `validate:` в `Core.Struct` и фабрике

**What to build:** автор доменного типа объявляет межполевую проверку опцией `validate:` и зовёт её из
фабрики через `Core.Struct.validate/1`. Проверка получает уже собранный struct, возвращает `:ok` или
`{:error, %Core.Error{}}` (включая `Error.many`), а неверный возврат — ошибка программиста. Тип без
опции ведёт себя как раньше.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] `use Core.Struct` принимает литеральную опцию `validate:`: `true` — функция `validate/1`, атом
      (кроме `false` и `nil`) — `name/1`; проверка MAY быть `defp`.
- [x] Нет названной функции или значение опции не `true`/имя — `CompileError` с меткой
      `Struct: validate:`.
- [x] `Core.Struct.validate/1` для типа без проверки и для `:ok` отдаёт `{:ok, struct}`,
      `{:error, %Core.Error{}}` и `Error.many` — как есть, любой другой возврат — `ArgumentError`
      с модулем и значением.
- [x] На входе тип чтения `t()`: `default:` подставлен, `optional:` может дать `nil`, на ПДн-месте
      допустим `%Core.Es.Personal.Destroyed{}`; проверка чистая и не нормализует значение.
- [x] `dump`, литерал `%S{}` и read-путь проверку не зовут; поведение типа без `validate:` не
      меняется.
- [x] `Core.Struct.validate/1` документирована как публичный контракт; тесты в `Core.StructTest` и
      фикстуре покрывают оба имени, `defp`, отсутствие функции, неверную опцию, все исходы
      `validate/1`; `make test` и `credo`/`dialyzer` зелёные.
