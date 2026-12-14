DOCKER ?= podman

# Порядок совпадает с .pre-commit-config.yaml.
.PHONY: default
default: boundary-check rules-check layout-check spec-check format-check compile compile-no-optional \
         consumer-check deps-clean xref dialyzer test reference-check credo audit

# Главный инвариант: библиотека не знает приложения-потребителя (`10-architecture.md`).
.PHONY: boundary-check
boundary-check:
	elixir scripts/boundary_lint.exs

# Свод правил `docs/rules` против стандарта из `docs/rules/00-index.md`.
.PHONY: rules-check
rules-check:
	elixir scripts/rules_lint.exs

# Разделители внутри модуля: `# ---` и `# ===== <имя> =====` (`docs/rules/20-agreements.md`).
.PHONY: layout-check
layout-check:
	elixir scripts/layout_lint.exs

# Форма результата в типах — через `Core.Result` (`docs/rules/20-agreements.md`, «Форма результата»).
.PHONY: spec-check
spec-check:
	elixir scripts/spec_lint.exs

# Сведение версии выпуска: `mix.exs`, `README.md` и верхний раздел `CHANGELOG.md` — одна версия,
# и та же, что у тега на коммите. У пререлиза (`X.Y.Z-rc.N`) CHANGELOG остаётся «Не выпущено».
# Вне выпуска («Не выпущено» в CHANGELOG) — всегда зелёный.
.PHONY: release-check
release-check:
	elixir scripts/release_lint.exs

# Свести версию: make release VERSION=X.Y.Z (три файла) или VERSION=X.Y.Z-rc.N (mix.exs и README.md).
# Коммит и тег — за оператором.
.PHONY: release
release:
	elixir scripts/release.exs $(VERSION)

.PHONY: iex
iex:
	iex -S mix

.PHONY: dialyzer
dialyzer:
	mix dialyzer

.PHONY: format
format:
	mix format

# В отличие от `format` — не правит файлы, а падает на неотформатированных.
.PHONY: format-check
format-check:
	mix format --check-formatted

.PHONY: compile
compile:
	mix compile --warnings-as-errors

# Сборка без optional-клиентов брокеров (rabbitmq_stream, brod) — так библиотека
# собирается у потребителя, которому они не нужны. Ловит ссылку на клиента из
# безусловного модуля раньше, чем её увидит потребитель. Флаг форсирует полную
# пересборку, следующий обычный `mix compile` возвращает полную сборку сам.
.PHONY: compile-no-optional
compile-no-optional:
	mix compile --no-optional-deps --warnings-as-errors

# Фикстура-потребитель (`fixtures/consumer/README.md`): её `lib/` — образец раскладки bounded context
# под `boundary_lint --consumer` и `spec_lint`, а предупреждения компилятора и Boundary сверяются с маркерами
# `# expect:` в её исходниках (храповик вывода типов и границ). Зависимости фикстуры тянутся, только
# когда их нет или lock библиотеки ушёл вперёд; окружение — всегда `dev`, один `_build`.
.PHONY: consumer-check
consumer-check:
	cd fixtures/consumer && elixir ../../scripts/boundary_lint.exs --consumer && \
		elixir ../../scripts/spec_lint.exs && export MIX_ENV=dev && \
		(mix deps.loadpaths --no-compile >/dev/null 2>&1 || mix deps.get) && \
		mix run --no-start --no-compile check.exs

.PHONY: test
test: infra-up
	mix test

# Только Postgres для reference-check: живой брокер ей не нужен. При DOCKER=true
# инфраструктуру поднимает внешний прогон, цель — no-op.
.PHONY: reference-db
reference-db:
	@if [ "$(DOCKER)" = "true" ]; then \
		echo "reference-db: DOCKER=true — шаг пропущен"; \
	else \
		$(DOCKER) compose -f deploy/infra/compose.yml up -d --wait postgres; \
	fi

# Runnable reference профилей app-crud, app-es и app-integration: сборка без optional-клиентов,
# линтеры раскладки, Credo с конфигом `reference`, тесты приложения и runtime-приёмка `check.exs`
# на отдельной БД project_reference_*.
.PHONY: reference-check
reference-check: reference-db
	cd reference && MIX_ENV=check mix deps.get --check-locked
	cd reference && MIX_ENV=check mix format --check-formatted
	cd reference && MIX_ENV=check mix compile --no-optional-deps --warnings-as-errors
	cd reference && elixir ../scripts/boundary_lint.exs --consumer lib
	cd reference && elixir ../scripts/spec_lint.exs
	mix credo --strict -C reference
	cd reference && MIX_ENV=test mix deps.get --check-locked
	cd reference && MIX_ENV=test mix ecto.drop --quiet || true
	cd reference && MIX_ENV=test mix ecto.create --quiet
	cd reference && MIX_ENV=test mix ecto.migrate --quiet
	cd reference && MIX_ENV=test mix test
	cd reference && MIX_ENV=check mix run --no-start --no-compile check.exs

# Tagged-прогон reference на живом RabbitMQ Stream: отдельная БД project_reference_stream,
# внешняя запись публикуется `Core.Mq.Stream.Writer`, её читает `Core.Mq.Stream.Reader` источника.
.PHONY: reference-stream
reference-stream: reference-db
	@if [ "$(DOCKER)" = "true" ]; then \
		echo "reference-stream: DOCKER=true — шаг пропущен"; \
	else \
		$(DOCKER) compose -f deploy/infra/compose.yml up -d --wait rabbitmq; \
	fi
	cd reference && MIX_ENV=stream mix deps.get --check-locked
	cd reference && MIX_ENV=stream mix ecto.drop --quiet || true
	cd reference && MIX_ENV=stream mix ecto.create --quiet
	cd reference && MIX_ENV=stream mix run --no-start check.exs --tag rabbit_stream

# Tagged-прогон reference на живом Kafka: отдельная БД project_reference_kafka, топик источника
# создаётся до старта, внешняя запись публикуется `Core.Mq.Kafka.Writer`, её читает
# `Core.Mq.Kafka.Reader` источника.
.PHONY: reference-kafka
reference-kafka: reference-db
	@if [ "$(DOCKER)" = "true" ]; then \
		echo "reference-kafka: DOCKER=true — шаг пропущен"; \
	else \
		$(DOCKER) compose -f deploy/infra/compose.yml up -d --wait kafka; \
	fi
	cd reference && MIX_ENV=kafka mix deps.get --check-locked
	cd reference && MIX_ENV=kafka mix ecto.drop --quiet || true
	cd reference && MIX_ENV=kafka mix ecto.create --quiet
	cd reference && MIX_ENV=kafka mix run --no-start check.exs --tag kafka

# Tagged-прогон reference Postgres DLQ на живом RabbitMQ Stream: отдельная БД
# project_reference_stream, невалидная внешняя запись публикуется `Core.Mq.Stream.Writer`,
# отказ источника возвращается release-задачей и перечитывается живым DLQ-деревом.
.PHONY: reference-dlq
reference-dlq: reference-db
	@if [ "$(DOCKER)" = "true" ]; then \
		echo "reference-dlq: DOCKER=true — шаг пропущен"; \
	else \
		$(DOCKER) compose -f deploy/infra/compose.yml up -d --wait rabbitmq; \
	fi
	cd reference && MIX_ENV=stream mix deps.get --check-locked
	cd reference && MIX_ENV=stream mix ecto.drop --quiet || true
	cd reference && MIX_ENV=stream mix ecto.create --quiet
	cd reference && MIX_ENV=stream mix run --no-start check.exs --tag dlq

# Cluster-контракт очереди outbox без брокера и лидер-элекции: включённая очередь с
# кластеризацией не стартует, `allow_cluster: true` — старт с warning, второе дерево на ноде
# не поднимается, после остановки процессов нет. Обычный `make` и `reference-check` его не гоняют.
.PHONY: reference-cluster
reference-cluster: reference-db
	cd reference && MIX_ENV=check mix deps.get --check-locked
	cd reference && MIX_ENV=check mix compile --no-optional-deps --warnings-as-errors
	cd reference && MIX_ENV=check mix run --no-start --no-compile check.exs --tag cluster

# Тесты, которым нужен живой RabbitMQ Stream (по умолчанию исключены тегом).
.PHONY: test-stream
test-stream: infra-up
	mix test --include rabbit_stream

# Тесты, которым нужен живой Kafka (по умолчанию исключены тегом). Образ брокера —
# `KAFKA_IMAGE` (`deploy/infra/compose.yml`).
.PHONY: test-kafka
test-kafka: infra-up
	mix test --include kafka

# Дымовой тест штатных дашбордов на стенде Prometheus + Grafana (по умолчанию исключён тегом).
# Тестовая БД нужна `test_helper.exs`, поэтому стенд инфраструктуры — как у остальных прогонов;
# образы — `PROMETHEUS_IMAGE` / `GRAFANA_IMAGE` (`deploy/infra/monitoring.yml`).
.PHONY: test-grafana
test-grafana: monitoring-up infra-up
	mix test --include grafana test/core/prom_ex/grafana_stand_test.exs

.PHONY: deps-clean
deps-clean:
	mix deps.clean --unused

.PHONY: credo
credo:
	mix credo --strict && mix credo --strict -C consumer

# Известные CVE в зависимостях: база mix_audit и advisories/retired самого Hex.
.PHONY: audit
audit:
	mix deps.audit
	mix hex.audit

# Храповик на циклы компиляции: новые добавлять нельзя. Порог 1 держит принятый цикл семейства
# Core.Es.Personal.Event (ADR-0084).
.PHONY: xref
xref:
	mix xref graph --format cycles --fail-above 1

.PHONY: docs
docs:
	mix docs

# ---

.PHONY: infra-up
infra-up:
	$(DOCKER) compose -f deploy/infra/compose.yml up -d --wait

.PHONY: infra-down
infra-down:
	$(DOCKER) compose -f deploy/infra/compose.yml down

# Стенд дымового теста дашбордов: Prometheus (скрейпит себя) и Grafana. Отдельно от `infra-up`:
# обычный `make` и `mix test` стенд не поднимают. Проект задан явно: `.env` инфраструктуры
# (`COMPOSE_PROJECT_NAME`) иначе переименовал бы стенд и `down` снёс бы чужую сеть.
.PHONY: monitoring-up
monitoring-up:
	$(DOCKER) compose -p core-monitoring -f deploy/infra/monitoring.yml up -d --wait

.PHONY: monitoring-down
monitoring-down:
	$(DOCKER) compose -p core-monitoring -f deploy/infra/monitoring.yml down
