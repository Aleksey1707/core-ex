# Identity-клаузы: генерируемый и рукописный код

## Что меняется

Pass-through-клауза — та, что возвращает вход без изменения формы. Пишется связкой:

```elixir
{:error, _} = error -> error
{:ok, _} = ok -> ok
{:ok, nil} = ok -> ok        # было {:ok, nil} -> {:ok, nil}
```

Реконструкция (`{:error, reason} -> {:error, reason}`) остаётся, только если меняет форму:
обёртка (`:exit, reason -> {:error, reason}`), нормализация, отбрасывание/замена полей.

`case`, у которого ВСЕ клаузы identity, удаляется — остаётся сам вызов.

## Генерируемый код (MUST, тикет 05)

Все — внутри `quote`/`quote(generated: true)`, линии по базовому коммиту:

- `lib/core/es/aggregate.ex:168,175`;
- `lib/core/es/aggregate/repo/pg.ex:218,227,228,238,248,263,277`;
- `lib/core/es/aggregate/process.ex:288,289`;
- `lib/core/es/outbox.ex:94`;
- `lib/core/repo/pg/state_stored.ex:316`;
- `lib/core/es/event/payload.ex:436` (строится как AST: `quote(do: ({:error, reason} -> {:error, reason}))`);
- `lib/core/codec/facade.ex:278`, `lib/core/codec/plugin/fields.ex:160` (те же AST-клаузы);
- `lib/core/codec/plugin/variants.ex:348,360,388,399,507`.

Clause с сужением struct остаётся: например `{:ok, %unquote(cfg.aggregate){} = state} -> {:ok, state}`
— это не identity (сужение типа), из такой пары связкой правится только error-клауза.

## Рукописный код (SHOULD, тот же коммит)

- `lib/core/web/params.ex:96,110,146` — error-клауза в `case` с работающей ok-клаузой;
- `lib/core/web/event.ex:304`, `lib/core/web/health_plug.ex:163`,
  `lib/core/codec/plugin/redump.ex:258,274`, `lib/core/codec/plugin/fields/kind.ex:401`;
- `lib/core/es/event/codec.ex:584` — error-клауза после сужения;
- `lib/core/es/aggregate/load/engine.ex:145`, `lib/core/es/personal/wire.ex:213`,
  `lib/core/es/event/message.ex:55`, `lib/core/es/event/codec.ex:981`, `lib/core/enum.ex:78,314`,
  `lib/core/options.ex:301`, `lib/core/clock/test.ex:181`, `lib/core/prim/date.ex:116`,
  `lib/core/helper/map.ex:16`, `lib/core/outbox/supervisor.ex:420`, `lib/core/repo/pg.ex:910` —
  проверить, identity ли случай: если `case` целиком identity — удалить `case`, иначе связать
  клаузу. Часть из них — уже связка (`{:error, _} = err -> err`), их не трогать.

Не менять смысл и порядок побочных эффектов; `raise`/`halt`-клаузы не трогать.

## Храповик фикстуры

1. `make consumer-check` до правки — зелёный (эталон).
2. После правки: `cd fixtures/consumer && MIX_ENV=dev mix run --no-start --no-compile check.exs --dump`
   — список фактических предупреждений. Сверить с маркерами `# expect:`:
   - исчезнувшие предупреждения → удалить соответствующие маркеры (они были про сужение типа
     результата библиотеки);
   - маркеры, где текст изменился, — поправить по `--dump`.
3. `make consumer-check` — зелёный. Число оставшихся маркеров записать в отчёт и CHANGELOG.
4. `fixtures/consumer/README.md` — если там описано число/смысл маркеров, обновить.

На 1.21 (`elixir` 1.21) маркеры ужесточаются обратно — пометка в ADR-0014 и в тикете.

## Документы

- `docs/adr/0014-consumer-type-safety-by-inference.md` — верхняя пометка (после шапки, до
  «Контекста»): ограничение 1.20 снято в 1.21; реконструкция pass-through не обязательна; на 1.20
  связка в недостижимой клаузе даёт `dynamic()` и точность временно ниже; когда снимать — повторная
  проверка фикстуры на финальном 1.21. В разделе «Граница типов»/«Цена» поправить формулировку
  «Недостижимая clause не должна возвращать голую переменную», чтобы она не противоречила норме:
  на 1.20 это временная цена, норма — связка.
- `CHANGELOG.md`, «Не выпущено» → «Ломающие изменения контракта» (или «Изменения контракта
  макросов», если пункт про генерируемый код): pass-through-клаузы генерируемого кода теперь
  возвращают связанный терм; на Elixir 1.20 вывод типа результата у недостижимой клаузы временно
  схлопывается в `dynamic()` — часть предупреждений фикстуры-потребителя снята до 1.21; `elixir:`
  не поднимается. Язык пункта — русский, как у остальных записей CHANGELOG.
