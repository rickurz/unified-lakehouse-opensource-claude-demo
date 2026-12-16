# Unified Lakehouse Open Source: ponto de entrada único para dev e CI.
# O CI usa exatamente estes alvos. Variáveis: PROFILE=min|full, ENV=dev|prod.

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory

PROFILE ?= min
ENV ?= dev
KUBE_CONTEXT ?= kind-lakehouse
# Portas do host para o Envoy Gateway (https://<serviço>.lakehouse.localtest.me).
HTTPS_PORT ?= 443
HTTP_PORT ?= 80

PROFILES := min full
ENVS := dev prod

ifeq ($(filter $(PROFILE),$(PROFILES)),)
  $(error PROFILE inválido: '$(PROFILE)'. Use PROFILE=min ou PROFILE=full)
endif
ifeq ($(filter $(ENV),$(ENVS)),)
  $(error ENV inválido: '$(ENV)'. Use ENV=dev ou ENV=prod)
endif

export PROFILE ENV KUBE_CONTEXT HTTPS_PORT HTTP_PORT

# Alvo ainda não implementado: falha com mensagem clara e a fase que o entrega.
define not_implemented
@echo "make $@: ainda não implementado. Chega na fase $(1) (ver docs/STATUS.md e docs/PRD.md)." >&2
@exit 2
endef

# Proteção: nada sobe nem é destruído fora do Kind (AWS só como referência estática).
define require_dev
@if [ "$(ENV)" != "dev" ]; then \
  echo "make $@: ENV=$(ENV) não é suportado. Este projeto só sobe e testa em Kind (ENV=dev); os módulos de Prod são validados estaticamente." >&2; \
  exit 2; \
fi
endef

##@ Ambiente

.PHONY: help
help: ## Lista os alvos disponíveis
	@awk 'BEGIN {FS = ":.*##"; printf "Uso: make <alvo> [PROFILE=min|full] [ENV=dev|prod]\n"} \
	  /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2 } \
	  /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' $(MAKEFILE_LIST)

.PHONY: tools
tools: ## Instala as ferramentas fixadas (mise), o helm-unittest e os hooks de pre-commit
	@command -v mise >/dev/null || { echo "mise não encontrado: https://mise.jdx.dev/getting-started.html" >&2; exit 1; }
	mise install
	mise exec -- pre-commit install
	scripts/tools/install-helm-unittest.sh

.PHONY: up
up: ## Cria o cluster Kind, aplica as stacks, espera o Argo CD e roda o smoke (PROFILE=min|full)
	$(require_dev)
	scripts/cluster/up.sh

.PHONY: down
down: ## Destrói o cluster e os dados locais, sem volumes órfãos
	$(require_dev)
	scripts/cluster/down.sh

.PHONY: credentials
credentials: ## Mostra as credenciais de demonstração geradas no bootstrap (OpenBao)
	$(require_dev)
	scripts/cluster/credentials.sh

.PHONY: reset-data
reset-data: ## Recria só os dados de demonstração (apaga as tabelas e roda a ingestão)
	$(require_dev)
	scripts/demo/ingest.sh --reset

##@ Demonstração e gates

.PHONY: smoke
smoke: ## Testes de integração contra o Kind (tests/smoke/<fase>/)
	$(require_dev)
	scripts/cluster/smoke.sh

.PHONY: demo
demo: ## Roteiro de demonstração do perfil ativo (cenários já implementados)
	$(require_dev)
	scripts/demo/run.sh

.PHONY: gate-full
gate-full: ## Gate completo: perfil full em Kind + cenários 1 a 11
	$(call not_implemented,F9)

##@ Qualidade

.PHONY: lint
lint: ## Lint estático completo (pre-commit em todos os arquivos + validate/trivy/helm)
	pre-commit run --all-files --show-diff-on-failure
	scripts/lint/static.sh

.PHONY: lint-fast
lint-fast: ## Lint só dos arquivos alterados (usado pelo hook Stop do Claude Code)
	scripts/lint/fast.sh

.PHONY: test
test: ## Testes de unidade: tofu test, opa test, pytest, helm unittest, kyverno test, hooks
	scripts/test/unit.sh
