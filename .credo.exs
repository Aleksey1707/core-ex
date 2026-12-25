# This file contains the configuration for Credo and you are probably reading
# this after creating it with `mix credo.gen.config`.
#
# If you find anything wrong or unclear in this file, please report an
# issue on GitHub: https://github.com/rrrene/credo/issues
#
%{
  #
  # You can have as many configs as you like in the `configs:` field.
  configs: [
    %{
      #
      # Run any config using `mix credo -C <name>`. If no config name is given
      # "default" is used.
      #
      name: "default",
      #
      # These are the files included in the analysis:
      files: %{
        #
        # You can give explicit globs or simply directories.
        # In the latter case `**/*.{ex,exs}` will be used.
        #
        included: [
          "lib/",
          "scripts/",
          "src/",
          "test/",
          "web/",
          "apps/*/lib/",
          "apps/*/src/",
          "apps/*/test/",
          "apps/*/web/"
        ],
        excluded: [~r"/_build/", ~r"/deps/", ~r"/node_modules/"]
      },
      #
      # Load and configure plugins here:
      #
      plugins: [],
      #
      # If you create your own checks, you must specify the source files for
      # them here, so they can be loaded by Credo before running the analysis.
      #
      requires: ["scripts/credo_checks.exs"],
      #
      # If you want to enforce a style guide and need a more traditional linting
      # experience, you can change `strict` to `true` below:
      #
      strict: true,
      #
      # To modify the timeout for parsing files, change this value:
      #
      parse_timeout: 5000,
      #
      # If you want to use uncolored output by default, you can change `color`
      # to `false` below:
      #
      color: true,
      #
      # You can customize the parameters of any check by adding a second element
      # to the tuple.
      #
      # To disable a check put `false` as second element:
      #
      #     {Credo.Check.Design.DuplicatedCode, false}
      #
      checks: %{
        enabled: [
          #
          ## Consistency Checks
          #
          {Credo.Check.Consistency.ExceptionNames, []},
          {Credo.Check.Consistency.LineEndings, []},
          {Credo.Check.Consistency.ParameterPatternMatching, []},
          {Credo.Check.Consistency.SpaceAroundOperators, []},
          {Credo.Check.Consistency.SpaceInParentheses, []},
          {Credo.Check.Consistency.TabsOrSpaces, []},

          #
          ## Design Checks
          #
          # You can customize the priority of any check
          # Priority values are: `low, normal, high, higher`
          #
          # AliasUsage противоречит 20-agreements.md («Алиасы модулей»): лист алиасится напрямую,
          # только пока короткое имя свободно, а при занятом — алиас родителя и вызов
          # `Parent.Leaf.fun(...)`, который чек требует заменить алиасом листа.
          # {Credo.Check.Design.AliasUsage,
          #  [priority: :low, if_nested_deeper_than: 2, if_called_more_often_than: 0]},
          {Credo.Check.Design.SkipTestWithoutComment, []},
          {Credo.Check.Design.TagFIXME, []},
          # You can also customize the exit_status of each check.
          # If you don't want TODO comments to cause `mix credo` to fail, just
          # set this value to 0 (zero).
          #
          {Credo.Check.Design.TagTODO, [exit_status: 2]},

          #
          ## Readability Checks
          #
          {Credo.Check.Readability.AliasOrder, []},
          {Credo.Check.Readability.FunctionNames, []},
          {Credo.Check.Readability.LargeNumbers, []},
          {Credo.Check.Readability.MaxLineLength, [priority: :low, max_length: 120]},
          {Credo.Check.Readability.ModuleAttributeNames, []},
          {Credo.Check.Readability.ModuleDoc, []},
          {Credo.Check.Readability.ModuleNames, []},
          {Credo.Check.Readability.MultiAlias, []},
          {Credo.Check.Readability.OneArityFunctionInPipe, []},
          {Credo.Check.Readability.OnePipePerLine, []},
          {Credo.Check.Readability.ParenthesesInCondition, []},
          {Credo.Check.Readability.ParenthesesOnZeroArityDefs, []},
          {Credo.Check.Readability.PipeIntoAnonymousFunctions, []},
          {Credo.Check.Readability.PredicateFunctionNames, []},
          {Credo.Check.Readability.PreferImplicitTry, []},
          {Credo.Check.Readability.RedundantBlankLines, []},
          {Credo.Check.Readability.Semicolons, []},
          {Credo.Check.Readability.SeparateAliasRequire, []},
          {Credo.Check.Readability.SpaceAfterCommas, []},
          {Credo.Check.Readability.StringSigils, []},
          {Credo.Check.Readability.TrailingBlankLine, []},
          {Credo.Check.Readability.TrailingWhiteSpace, []},
          {Credo.Check.Readability.UnnecessaryAliasExpansion, []},
          {Credo.Check.Readability.VariableNames, []},
          {Credo.Check.Readability.WithCustomTaggedTuple, []},
          {Credo.Check.Readability.WithSingleClause, []},

          #
          ## Refactoring Opportunities
          #
          {Credo.Check.Refactor.Apply, []},
          {Credo.Check.Refactor.CondStatements, []},
          {Credo.Check.Refactor.CyclomaticComplexity, []},
          {Credo.Check.Refactor.DoubleBooleanNegation, []},
          {Credo.Check.Refactor.FilterCount, []},
          {Credo.Check.Refactor.FilterFilter, []},
          {Credo.Check.Refactor.FilterReject, []},
          {Credo.Check.Refactor.FunctionArity, []},
          # Logger вместо IO.puts (20-agreements.md, «Логирование (`Logger`)»); вывод mix-задачи —
          # через `Mix.shell()`, команды релиза и скрипты `scripts/`, где Mix нет, — `IO.puts`.
          {Credo.Check.Refactor.IoPuts,
           [
             files: %{
               excluded: [
                 "test/",
                 "scripts/",
                 "lib/core/release.ex",
                 "lib/core/outbox/release.ex",
                 "lib/core/mq/dlq/release.ex"
               ]
             }
           ]},
          {Credo.Check.Refactor.LongQuoteBlocks, []},
          {Credo.Check.Refactor.MapJoin, []},
          {Credo.Check.Refactor.MapMap, []},
          {Credo.Check.Refactor.MatchInCondition, []},
          {Credo.Check.Refactor.NegatedConditionsInUnless, []},
          {Credo.Check.Refactor.NegatedConditionsWithElse, []},
          {Credo.Check.Refactor.NegatedIsNil, []},
          {Credo.Check.Refactor.Nesting, []},
          {Credo.Check.Refactor.RedundantWithClauseResult, false},
          {Credo.Check.Refactor.RejectFilter, []},
          {Credo.Check.Refactor.RejectReject, []},
          {Credo.Check.Refactor.UnlessWithElse, []},
          {Credo.Check.Refactor.UtcNowTruncate, []},
          {Credo.Check.Refactor.WithClauses, []},

          #
          ## Warnings
          #
          {Credo.Check.Warning.ApplicationConfigInModuleAttribute, []},
          {Credo.Check.Warning.BoolOperationOnSameValues, []},
          {Credo.Check.Warning.Dbg, []},
          {Credo.Check.Warning.ExpensiveEmptyEnumCheck, []},
          {Credo.Check.Warning.IExPry, []},
          {Credo.Check.Warning.IoInspect, []},
          {Credo.Check.Warning.MapGetUnsafePass, []},
          {Credo.Check.Warning.MissedMetadataKeyInLoggerConfig, []},
          {Credo.Check.Warning.OperationOnSameValues, []},
          {Credo.Check.Warning.OperationWithConstantResult, []},
          {Credo.Check.Warning.RaiseInsideRescue, []},
          {Credo.Check.Warning.SpecWithStruct, []},
          {Credo.Check.Warning.StructFieldAmount, []},
          {Credo.Check.Warning.UnsafeExec, []},
          {Credo.Check.Warning.UnusedEnumOperation, []},
          {Credo.Check.Warning.UnusedFileOperation, []},
          {Credo.Check.Warning.UnusedKeywordOperation, []},
          {Credo.Check.Warning.UnusedListOperation, []},
          {Credo.Check.Warning.UnusedMapOperation, []},
          {Credo.Check.Warning.UnusedPathOperation, []},
          {Credo.Check.Warning.UnusedRegexOperation, []},
          {Credo.Check.Warning.UnusedStringOperation, []},
          {Credo.Check.Warning.UnusedTupleOperation, []},
          {Credo.Check.Warning.WrongTestFilename, []},
          #
          # Включены осознанно: проверяют правила из docs/rules/ и гигиену окружения
          #   Specs — 20-agreements.md
          #   UnsafeToAtom — 20-agreements.md («Атомы из внешних данных»)
          #   CredoChecks.FunctionExported — 20-agreements.md («Экспорт модуля»), scripts/credo_checks.exs
          #   CredoChecks.UseOpts — 20-agreements.md («Опции `use`»), scripts/credo_checks.exs
          #   CredoChecks.OptsSchema — 20-agreements.md («Схема опций функции»), scripts/credo_checks.exs
          #   CredoChecks.StartLinkOpts — 17-otp-concurrency.md («`init/1`»), scripts/credo_checks.exs
          #   CredoChecks.OptsDisable — запрет подавления проверок опций,
          #     docs/rules/app/20-agreements.md («Схема опций и ратчет»), scripts/credo_checks.exs
          #   CredoChecks.UseOptsPerLine — 20-agreements.md («Стиль кодирования»), scripts/credo_checks.exs
          #   CredoChecks.ConstantMapPerLine — 20-agreements.md («Стиль кодирования»),
          #     scripts/credo_checks.exs
          #   CredoChecks.EnumValuesTable — 11-domain.md («Описание значений в `@moduledoc`»),
          #     scripts/credo_checks.exs
          #   CredoChecks.ShortDo — 20-agreements.md («`do:`-форма»), scripts/credo_checks.exs
          #   CredoChecks.Shortdoc — 20-agreements.md («`@shortdoc`, `@deprecated`, `@since`»)
          #   LeakyEnvironment — утечка окружения в подпроцессы
          #   MixEnv — runtime-конфиг вместо `Mix.env/0`
          #   PassAsyncInTestCases — 19-testing.md
          {Credo.Check.Readability.Specs, [files: %{excluded: ["test/"]}]},
          {Credo.Check.Refactor.PassAsyncInTestCases, []},
          {Credo.Check.Warning.LeakyEnvironment, []},
          {Credo.Check.Warning.MixEnv, []},
          # `use` и вложенные модули/атрибуты плавают: в проекте `use` — это DSL на алиасах
          # (`use Repo.Pg.Schema, entity: Agg, id: Agg.ID`), а `use Repo.Pg.Schema` по
          # 13-repos.md обязан идти после блока `schema` (иначе нет defstruct).
          {Credo.Check.Readability.StrictModuleLayout,
           [ignore: ~w/use module_attribute module defstruct type typep opaque callback/a]},
          {Credo.Check.Warning.UnsafeToAtom, [files: %{excluded: ["test/"]}]},
          {CredoChecks.FunctionExported, [files: %{excluded: ["lib/core/helper/module.ex"]}]},
          {CredoChecks.UseOpts,
           [
             files: %{included: ["lib/"]},
             ignore: ["lib/core/dao.ex:__using__/1"]
           ]},
          {CredoChecks.OptsSchema, [files: %{included: ["lib/"]}]},
          {CredoChecks.StartLinkOpts, [files: %{included: ["lib/"]}]},
          {CredoChecks.OptsDisable, [files: %{included: ["lib/"]}]},
          {CredoChecks.UseOptsPerLine, []},
          {CredoChecks.ConstantMapPerLine, [files: %{included: ["lib/", "test/", "scripts/"]}]},
          {CredoChecks.EnumValuesTable, [files: %{included: ["lib/", "test/support/"]}]},
          # `do:`-форма — 20-agreements.md, «`do:`-форма»; `@shortdoc` — «`@shortdoc`, `@deprecated`,
          # `@since`».
          {CredoChecks.ShortDo, [files: %{included: ["lib/", "test/"]}]},
          {CredoChecks.Shortdoc, [files: %{included: ["lib/mix/tasks/"]}]}
        ],
        disabled: [
          # `_` и `_name` несут разный смысл: первое — «значение не важно вообще»
          # (`{:ok, _}`, `_ -> false`), второе — «не важно, но читателю стоит знать, что это»
          # (`_reason`, `_state`). Проверка требует единообразия в любой настройке
          # (`force:` / авто-детект) и ловит только идиоматичные места.
          # См. docs/rules/app/20-agreements.md, «Настройки Credo».
          {Credo.Check.Consistency.UnusedVariableNames, []},
          # Ловит `x ++ [:a]`, но пропускает соседнее `x ++ [:a, :b]` — синтаксическая
          # проверка, не отличающая горячий цикл от разовой сборки имени метрики.
          # Места, где `++` нужен по порядку элементов, она делает только хуже.
          # См. docs/rules/app/20-agreements.md, «Настройки Credo».
          {Credo.Check.Refactor.AppendSingleItem, []},
          #
          # Controversial and experimental checks (opt-in, just move the check to `:enabled`
          #   and be sure to use `mix credo --strict` to see low priority checks)
          #
          {Credo.Check.Consistency.MultiAliasImportRequireUse, []},
          {Credo.Check.Design.DuplicatedCode, []},
          # AliasAs остаётся выключенным: проверка принадлежит ярусу потребителя и включается там
          # с `ignore:` профилей Codec (docs/rules/app/20-agreements.md, «Настройки Credo»).
          {Credo.Check.Readability.AliasAs, []},
          {Credo.Check.Readability.BlockPipe, []},
          {Credo.Check.Readability.ImplTrue, []},
          {Credo.Check.Readability.NestedFunctionCalls, []},
          {Credo.Check.Readability.SingleFunctionToBlockPipe, []},
          {Credo.Check.Readability.SinglePipe, []},
          {Credo.Check.Refactor.ABCSize, []},
          {Credo.Check.Refactor.CondInsteadOfIfElse, []},
          {Credo.Check.Refactor.ModuleDependencies, []},
          {Credo.Check.Refactor.PipeChainStart, []},
          {Credo.Check.Refactor.VariableRebinding, []},
          {Credo.Check.Warning.LazyLogging, []}
          # {Credo.Check.Warning.UnusedOperation, [{MyMagicModule, [:fun1, :fun2]}]}

          # {Credo.Check.Refactor.MapInto, []},

          #
          # Custom checks can be created using `mix credo.gen.check`.
          #
        ]
      }
    },
    %{
      # Фикстура-потребитель (`fixtures/consumer`, ADR-0014) — вне `included:` основного конфига:
      # её код намеренно не держится под всеми проверками библиотеки. Здесь — только проверки
      # сводов, которые потребитель получает вместе с `Core.*` (`mix credo --strict -C consumer`);
      # сценарии добавлены, чтобы правило алиасов действовало и на них.
      name: "consumer",
      files: %{
        included: ["fixtures/consumer/lib/", "fixtures/consumer/scenarios/"],
        excluded: [~r"/_build/", ~r"/deps/"]
      },
      requires: ["scripts/credo_checks.exs"],
      strict: true,
      color: true,
      checks: %{
        enabled: [
          # Проверки опций и раскладки действуют на `lib/`, как в конфиге библиотеки; сценарии —
          # намеренно ошибочный код, поэтому для них включён только `AliasAs`.
          {CredoChecks.UseOptsPerLine, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.ConstantMapPerLine, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.EnumValuesTable, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.OptsSchema, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.UseOpts, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.StartLinkOpts, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {CredoChecks.OptsDisable, [files: %{included: ["fixtures/consumer/lib/"]}]},
          {Credo.Check.Readability.AliasAs,
           [
             ignore: [
               "Consumer.Codec.Internal",
               "Consumer.Codec.External",
               "Consumer.Codec.Prim.Internal",
               "Consumer.Codec.Prim.External"
             ]
           ]}
        ]
      }
    },
    %{
      # Runnable reference (`reference/`) — пример приложения на `Core.*`: свои профили и домен,
      # поэтому область — `reference/lib/`, `reference/test/` и `check.exs`, а не `lib/` конфига
      # `default`. Прогон из корня: `mix credo --strict -C reference` (шаг `reference-check`).
      name: "reference",
      files: %{
        included: ["reference/lib/", "reference/test/", "reference/check.exs"],
        excluded: [~r"/_build/", ~r"/deps/"]
      },
      requires: ["scripts/credo_checks.exs"],
      strict: true,
      color: true,
      checks: %{
        enabled: [
          # Проверки опций действуют на `lib/`, как в конфиге библиотеки; `AliasAs` — на весь
          # включённый код, включая тесты и `check.exs`.
          {CredoChecks.OptsSchema, [files: %{included: ["reference/lib/"]}]},
          {CredoChecks.UseOpts, [files: %{included: ["reference/lib/"]}]},
          {CredoChecks.StartLinkOpts, [files: %{included: ["reference/lib/"]}]},
          {CredoChecks.OptsDisable, [files: %{included: ["reference/lib/"]}]},
          {Credo.Check.Readability.AliasAs,
           [
             ignore: [
               "Project.Codec.Internal",
               "Project.Codec.External",
               "Project.Codec.Prim.Internal",
               "Project.Codec.Prim.External"
             ]
           ]}
        ]
      }
    }
  ]
}
