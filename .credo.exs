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
               excluded: ["test/", "scripts/", "lib/core/release.ex", "lib/core/outbox/release.ex", "lib/core/mq/dlq/release.ex"]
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
          #   CredoChecks.UseOptsPerLine — 20-agreements.md («Стиль кодирования»), scripts/credo_checks.exs
          #   CredoChecks.EnumValuesTable — 11-domain.md («Описание значений в `@moduledoc`»),
          #     scripts/credo_checks.exs
          #   CredoChecks.ShortDo — 20-agreements.md («`do:`-форма»), scripts/credo_checks.exs
          #   CredoChecks.Shortdoc — 20-agreements.md («`@shortdoc`, `@deprecated`, `@since`»)
          #   LeakyEnvironment — утечка окружения в подпроцессы
          #   MixEnv — runtime-конфиг вместо `Mix.env/0`
          #   PassAsyncInTestCases — 19-testing.md
          # AliasAs НЕ включаем: конфликтует с InCodec / OutCodec (docs/rules/app/20-agreements.md).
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
          {CredoChecks.UseOpts, [files: %{included: ["lib/"]}]},
          {CredoChecks.OptsSchema, [files: %{included: ["lib/"]}]},
          {CredoChecks.UseOptsPerLine, []},
          {CredoChecks.EnumValuesTable, [files: %{included: ["lib/", "test/support/"]}]},
          # `do:`-форма — 20-agreements.md, «`do:`-форма»; `@shortdoc` — «`@shortdoc`, `@deprecated`,
          # `@since`». Исключения `ShortDo` — ratchet по файлам, где нарушения ещё есть (тикеты 03/04
          # их убирают); список сокращается, `# credo:disable` не используется.
          {CredoChecks.ShortDo,
           [
             files: %{
               included: ["lib/", "test/"],
               # Ratchet: файлы, где нарушения ещё есть; список только сокращается (тикеты 03/04).
               excluded: [
                 "lib/core/bind.ex",
                 "lib/core/cgroup.ex",
                 "lib/core/codec.ex",
                 "lib/core/codec/facade.ex",
                 "lib/core/codec/plugin/clauses.ex",
                 "lib/core/codec/plugin/fields.ex",
                 "lib/core/codec/plugin/fields/kind.ex",
                 "lib/core/codec/plugin/opts.ex",
                 "lib/core/codec/plugin/redump.ex",
                 "lib/core/codec/plugin/variants.ex",
                 "lib/core/context/accessor.ex",
                 "lib/core/duration_parser.ex",
                 "lib/core/enum.ex",
                 "lib/core/error.ex",
                 "lib/core/es/aggregate/load/engine.ex",
                 "lib/core/es/aggregate/load/plan.ex",
                 "lib/core/es/aggregate/process/execution.ex",
                 "lib/core/es/aggregate/repo/pg.ex",
                 "lib/core/es/aggregate/repo/pg/snapshot.ex",
                 "lib/core/es/check.ex",
                 "lib/core/es/cmd.ex",
                 "lib/core/es/event/codec.ex",
                 "lib/core/es/event/family.ex",
                 "lib/core/es/event/payload.ex",
                 "lib/core/es/event_compat_case.ex",
                 "lib/core/es/key_reservation.ex",
                 "lib/core/es/personal/key_store/pg.ex",
                 "lib/core/es/personal/marker.ex",
                 "lib/core/es/personal/plan.ex",
                 "lib/core/es/personal/port.ex",
                 "lib/core/es/personal/test.ex",
                 "lib/core/es/personal/wire.ex",
                 "lib/core/es/projection/batch.ex",
                 "lib/core/es/projection/reader.ex",
                 "lib/core/es/projection_case.ex",
                 "lib/core/es/store.ex",
                 "lib/core/es/store/write.ex",
                 "lib/core/field.ex",
                 "lib/core/field/meta/personal.ex",
                 "lib/core/field/spec.ex",
                 "lib/core/helper/after_commit.ex",
                 "lib/core/helper/field_check.ex",
                 "lib/core/helper/opts.ex",
                 "lib/core/labels/check.ex",
                 "lib/core/labels/completeness_case.ex",
                 "lib/core/labels/description.ex",
                 "lib/core/labels/event.ex",
                 "lib/core/labels/fields.ex",
                 "lib/core/labels/id.ex",
                 "lib/core/labels/text.ex",
                 "lib/core/labels/walk.ex",
                 "lib/core/mq/kafka/partitioner.ex",
                 "lib/core/mq/kafka/reader.ex",
                 "lib/core/mq/kafka/writer.ex",
                 "lib/core/mq/prom_ex.ex",
                 "lib/core/mq/stream/codec.ex",
                 "lib/core/mq/stream/reader.ex",
                 "lib/core/options.ex",
                 "lib/core/outbox/delivery/mq.ex",
                 "lib/core/outbox/release.ex",
                 "lib/core/outbox/repo/pg.ex",
                 "lib/core/outbox/supervisor.ex",
                 "lib/core/prim.ex",
                 "lib/core/prim/compose.ex",
                 "lib/core/prim/date.ex",
                 "lib/core/prim/date_time.ex",
                 "lib/core/prim/decimal.ex",
                 "lib/core/prim/integer.ex",
                 "lib/core/prim/opts.ex",
                 "lib/core/prim/uuid.ex",
                 "lib/core/prim/wrapper.ex",
                 "lib/core/prom_ex/dashboards.ex",
                 "lib/core/pubsub/mq_publisher.ex",
                 "lib/core/pubsub/mq_subscriber_reliable.ex",
                 "lib/core/pubsub/mq_subscriber_reliable/step.ex",
                 "lib/core/pubsub/mq_subscriber_reliable/supervisor.ex",
                 "lib/core/pubsub/outbox_publisher.ex",
                 "lib/core/repo/pg.ex",
                 "lib/core/repo/pg/children.ex",
                 "lib/core/repo/pg/state_stored.ex",
                 "lib/core/repo/sc.ex",
                 "lib/core/security/secret.ex",
                 "lib/core/struct.ex",
                 "lib/core/union.ex",
                 "lib/core/validator/date.ex",
                 "lib/core/validator/date_time.ex",
                 "lib/core/validator/decimal.ex",
                 "lib/core/validator/integer.ex",
                 "lib/core/validator/string.ex",
                 "lib/core/validator/uuid.ex",
                 "lib/core/view/opts.ex",
                 "lib/core/web/api_spec_case.ex",
                 "lib/core/web/error_mapper.ex",
                 "lib/core/web/params.ex",
                 "test/core/bind_test.exs",
                 "test/core/codec/plugin_fields_test.exs",
                 "test/core/codec/plugin_redump_test.exs",
                 "test/core/codec/plugin_variants_test.exs",
                 "test/core/es/aggregate/load/decision_test.exs",
                 "test/core/es/aggregate/load/source_test.exs",
                 "test/core/es/aggregate/load_test.exs",
                 "test/core/es/aggregate/read_repo/snapshotted_test.exs",
                 "test/core/es/aggregate/repo/pg/snapshotted_test.exs",
                 "test/core/es/aggregate/repo/pg_test.exs",
                 "test/core/es/event/codec_personal_test.exs",
                 "test/core/es/key_reservation_test.exs",
                 "test/core/es/operation_test.exs",
                 "test/core/es/personal/port_test.exs",
                 "test/core/es/personal/snapshot_test.exs",
                 "test/core/es/personal/state_test.exs",
                 "test/core/es/projection/await_test.exs",
                 "test/core/field/spec_test.exs",
                 "test/core/labels/refs_test.exs",
                 "test/core/mq/stream/writer_test.exs",
                 "test/core/outbox/test_test.exs",
                 "test/core/pubsub/mq_subscriber_reliable_test.exs",
                 "test/core/repo/pg/state_stored_test.exs",
                 "test/core/web/api_spec_case_test.exs",
                 "test/support/es_aggregate_read_repo_contract.ex",
                 "test/support/es_fixture/account.ex",
                 "test/support/es_store_rows.ex",
                 "test/support/kafka_fake.ex"
               ]
             }
           ]},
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
      # сводов, которые потребитель получает вместе с `Core.*` (`mix credo --strict -C consumer`).
      name: "consumer",
      files: %{included: ["fixtures/consumer/lib/"], excluded: [~r"/_build/", ~r"/deps/"]},
      requires: ["scripts/credo_checks.exs"],
      strict: true,
      color: true,
      checks: %{
        enabled: [
          {CredoChecks.UseOptsPerLine, []},
          {CredoChecks.EnumValuesTable, []}
        ]
      }
    }
  ]
}
