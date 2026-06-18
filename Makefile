# Swift Registry — developer tasks. Run `make help`.
# Targets self-guard so the repo is usable during the early phased build.

SHELL := /bin/bash
COMPOSE ?= docker compose
COMPOSE_FILE ?= docker-compose.yml

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nSwift Registry — make targets\n\n"} \
		/^[a-zA-Z0-9_.-]+:.*##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 } \
		/^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) }' $(MAKEFILE_LIST)
	@echo ""

##@ Local development
.PHONY: dev
dev: ## Start the full local stack (postgres, redis, minio, mailpit, api, worker, web)
	# --wait: 서비스 healthy + minio-init(버킷 생성) 완료까지 블록. 후속 seed/api가 버킷 누락에 부딪히지 않도록.
	@if [ -f "$(COMPOSE_FILE)" ]; then $(COMPOSE) -f $(COMPOSE_FILE) up -d --build --wait --wait-timeout 180; \
	else echo "→ $(COMPOSE_FILE) not present yet (Phase 0). See the Roadmap tracking issue."; fi

.PHONY: dev-down
dev-down: ## Stop the local stack
	@if [ -f "$(COMPOSE_FILE)" ]; then $(COMPOSE) -f $(COMPOSE_FILE) down; \
	else echo "→ nothing to stop ($(COMPOSE_FILE) not present yet)."; fi

.PHONY: logs
logs: ## Tail local stack logs
	@if [ -f "$(COMPOSE_FILE)" ]; then $(COMPOSE) -f $(COMPOSE_FILE) logs -f --tail=100; fi

.PHONY: seed
seed: ## Seed demo data (org, scopes, packages, releases)
	@if [ -x scripts/seed.sh ]; then scripts/seed.sh; else echo "→ scripts/seed.sh not present yet (Phase 1)."; fi

##@ Build & test
.PHONY: build
build: build-server build-web build-mcp ## Build all packages that exist

.PHONY: build-server
build-server: ## swift build (if server/Package.swift exists)
	@if [ -f server/Package.swift ]; then cd server && swift build; else echo "→ skip server (no Package.swift yet)."; fi

.PHONY: build-web
build-web: ## web build (if web/package.json exists)
	@if [ -f web/package.json ]; then cd web && (pnpm install --frozen-lockfile || pnpm install) && pnpm build; else echo "→ skip web (no package.json yet)."; fi

.PHONY: build-mcp
build-mcp: ## mcp build (if mcp/package.json exists)
	@if [ -f mcp/package.json ]; then cd mcp && (pnpm install --frozen-lockfile || pnpm install) && pnpm build; else echo "→ skip mcp (no package.json yet)."; fi

.PHONY: test
test: ## Run all test suites that exist
	@if [ -f server/Package.swift ]; then cd server && swift test; else echo "→ skip server tests."; fi
	@if [ -f web/package.json ]; then cd web && pnpm run --if-present test; else echo "→ skip web tests."; fi
	@if [ -f mcp/package.json ]; then cd mcp && pnpm run --if-present test; else echo "→ skip mcp tests."; fi

.PHONY: lint
lint: ## Lint/format-check across packages
	@if [ -f web/package.json ]; then cd web && pnpm run --if-present lint; fi
	@if [ -f mcp/package.json ]; then cd mcp && pnpm run --if-present lint; fi
	@if command -v swiftformat >/dev/null 2>&1; then \
		if [ -d server ]; then swiftformat --lint server; fi; \
	else echo "→ swiftformat 미설치 — skip"; fi

.PHONY: fmt
fmt: ## Auto-format code
	@if command -v swiftformat >/dev/null 2>&1; then \
		if [ -d server ]; then swiftformat server; fi; \
	else echo "→ swiftformat 미설치 — skip"; fi
	@if [ -f web/package.json ]; then cd web && pnpm run --if-present format; fi
	@if [ -f mcp/package.json ]; then cd mcp && pnpm run --if-present format; fi

##@ Contracts & ops
.PHONY: openapi
openapi: ## Generate the OpenAPI spec into contracts/openapi
	@if [ -x scripts/generate-openapi.sh ]; then scripts/generate-openapi.sh; else echo "→ scripts/generate-openapi.sh not present yet (Phase 2)."; fi

.PHONY: backup
backup: ## Back up PostgreSQL to S3
	@if [ -x scripts/backup-postgres.sh ]; then scripts/backup-postgres.sh; else echo "→ scripts/backup-postgres.sh not present yet (Phase 13)."; fi

.PHONY: clean
clean: ## Remove build artifacts
	@rm -rf server/.build web/.next web/out mcp/dist 2>/dev/null || true
	@echo "cleaned build artifacts."
