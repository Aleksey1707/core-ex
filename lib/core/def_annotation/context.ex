defmodule Core.DefAnnotation.Context do
  @moduledoc """
  Контекст колбэков владельца аннотации: `c:Core.DefAnnotation.declare/1` и
  `c:Core.DefAnnotation.wrap/3`.

  `env` — окружение места раскрытия; у головы без тела `env.function` ещё `nil`, поэтому
  арность функции несёт отдельное поле `function`. `call` — голова функции, как она написана,
  вместе с `when`. `value` — значение атрибута владельца над функцией, `options` — его опция
  `options:` из `Core.DefAnnotation.install/3`.

  `attribute` и `label` в контекст не входят: это константы владельца, известные ему из
  `install`.
  """

  @enforce_keys [:env, :call, :value, :function, :options]
  defstruct [:env, :call, :value, :function, :options]

  @typedoc "Контекст объявления и обёртки одной функции."
  @type t :: %__MODULE__{
          env: Macro.Env.t(),
          call: Macro.t(),
          value: term(),
          function: {atom(), arity()},
          options: keyword()
        }
end
