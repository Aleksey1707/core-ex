defmodule Core.Labels.Resolver do
  @moduledoc """
  Резолвер имён словаря ссылок: текущее имя записи по её id (ADR-0063).

  Реализуется обычным модулем контекста-владельца записи с `@behaviour Core.Labels.Resolver` —
  `<Aggregate>.Resolver` или `<ReadModel>.Resolver` (при нескольких резолверах — имя по назначению),
  а модуль называется в `resolver:` у `use Core.Labels.ID` её Prim-идентификатора:

      defmodule Project.Domain.Sales.Account.Resolver do
        @behaviour Core.Labels.Resolver

        alias Core.Context
        alias Project.Domain.Sales.Account.ReadRepo
        require Core.Config

        @read_repo Core.Config.repo!(ReadRepo)

        @impl true
        def get_names(ids, %Context{} = context), do: @read_repo.get_names(ids, context)
      end

  `Core.Labels` зовёт `get_names/2` по имени модуля напрямую, без `Core.Config.repo!/1`, поэтому
  `resolver:` называет сам модуль-резолвер, а не behaviour `ReadRepo`. Резолвер MAY быть тонким
  фасадом над `ReadRepo` своего контекста (экспортированным, если его читает и другой контекст):
  получить его через `Core.Config.repo!(ReadRepo)` и делегировать `get_names/2` либо отобразить
  узкий `View` в `Core.Labels.Refs.t()`.

  `Core.Labels.Refs.get/2` зовёт `get_names/2` один раз на резолвер пачкой уникальных id страницы
  событий. Ответ — имя по каждому id; у записи без имени — `nil`. Id незаведённой записи — отказ
  `{:error, _}`, и он становится итогом словаря. У `get_names/2` нет `wait:`, поэтому свежесть и кеш
  имён определяются контрактом `ReadRepo` и самим резолвером.

  Исключение — запись, которую приложение грузит из внешней системы: резолвер MAY отдать `nil` на id
  записи, ещё не загруженной, — ссылка законна, запись просто не пришла. Цена: мусорный id такой
  записи не ловится и выходит как запись без имени. Незаведённая собственная запись контекста —
  по-прежнему отказ.
  """

  alias Core.Context
  alias Core.Labels.Refs
  alias Core.Result

  @doc "Текущие имена записей по их id."
  @callback get_names(ids :: [struct()], context :: Context.t()) :: Result.t(Refs.t())
end
