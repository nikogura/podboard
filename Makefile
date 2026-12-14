.PHONY: build build-ui build-go deps test test-reproducible test-integration test-integration-real test-binary test-docker test-k8s test-install test-all clean clean-ui docker-build docker-push lint help

# Variables
BINARY_NAME=podboard
DOCKER_REPO?=ghcr.io/nikogura/podboard
VERSION?=dev
BIN := bin
GOLANGCI_LINT_VERSION ?= v2.16.0
NAMEDRETURNS_VERSION ?= v0.2.3
GOLANGCI_LINT := $(BIN)/golangci-lint
NAMEDRETURNS := $(BIN)/namedreturns

# The Go build is hermetic and reproducible: it reads only vendor/ and the committed UI output,
# with the toolchain pinned in go.mod and no network. Two builds of one commit are byte-identical;
# test-reproducible proves it on every run.
GO_BUILD := GOTOOLCHAIN=local CGO_ENABLED=0 go build -mod=vendor -trimpath

help: ## Show this help message
	@echo 'Usage: make [target]'
	@echo ''
	@echo 'Targets:'
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "  %-18s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

build: build-go ## Build the application from committed inputs

# The UI build is a code generation step, not part of the build. Next.js output is not
# reproducible, so it is generated here, reviewed, and committed under pkg/ui/dist, where the Go
# binary embeds it. Run this after changing the UI source and commit the result.
build-ui: ## Regenerate the committed UI output from pkg/ui/src
	cd pkg/ui && npm ci && npm run build

build-go: ## Build the Go binary
	$(GO_BUILD) -o $(BINARY_NAME) .

deps: $(GOLANGCI_LINT) $(NAMEDRETURNS) ## Install pinned lint tools into bin/

$(GOLANGCI_LINT):
	mkdir -p $(BIN)
	GOBIN=$(abspath $(BIN)) go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION)

$(NAMEDRETURNS):
	mkdir -p $(BIN)
	GOBIN=$(abspath $(BIN)) go install github.com/nikogura/namedreturns@$(NAMEDRETURNS_VERSION)

test: test-reproducible ## Run unit tests and prove the build reproducible
	go test -mod=vendor -v ./...

test-reproducible: ## Build twice and require identical binaries
	@mkdir -p $(BIN)
	$(GO_BUILD) -o $(BIN)/$(BINARY_NAME).first .
	$(GO_BUILD) -o $(BIN)/$(BINARY_NAME).second .
	@cmp $(BIN)/$(BINARY_NAME).first $(BIN)/$(BINARY_NAME).second && echo "reproducible: $$(sha256sum $(BIN)/$(BINARY_NAME).first | cut -c1-64)"
	@rm -f $(BIN)/$(BINARY_NAME).first $(BIN)/$(BINARY_NAME).second

test-integration: ## Run integration tests with mocks
	go test -mod=vendor -v ./test -run TestPodboardIntegration

test-integration-real: ## Run integration tests against real infrastructure
	@echo "⚠️  Running tests against real infrastructure!"
	@echo "Required environment variables:"
	@echo "  - PODBOARD_REAL_TEST=true"
	@echo "  - PODBOARD_SERVER_URL (optional, defaults to http://localhost:9999)"
	@echo "  - KUBERNETES_CONFIG (path to kubeconfig, defaults to ~/.kube/config)"
	@echo "  - NAMESPACE (default namespace, defaults to 'default')"
	@echo ""
	PODBOARD_REAL_TEST=true go test -mod=vendor -v ./test -run TestPodboardRealInfrastructure

clean: ## Remove build artifacts and installed tools
	rm -f $(BINARY_NAME)
	rm -rf $(BIN)

clean-ui: ## Remove UI dependencies (the committed output stays)
	cd pkg/ui && rm -rf node_modules .next

docker-build: ## Build Docker image
	docker build -t $(DOCKER_REPO):$(VERSION) .

docker-push: docker-build ## Build and push Docker image
	docker push $(DOCKER_REPO):$(VERSION)

dev-server: ## Start development server
	@echo "Starting development server..."
	go run -mod=vendor . server --bind-address=0.0.0.0:3001

dev-ui: ## Start UI development server
	cd pkg/ui && npm run dev

lint: deps ## Run linters
	@echo "Running namedreturns linter..."
	$(NAMEDRETURNS) ./...
	@echo "Running golangci-lint..."
	$(GOLANGCI_LINT) run
	@echo "Running ESLint on TypeScript..."
	cd pkg/ui && npx eslint 'src/**/*.{ts,tsx}' --max-warnings 0

test-binary: build ## Test built binaries (requires PODBOARD_BINARY_TEST=true)
	@echo "Testing binary releases..."
	@echo "Set PODBOARD_BINARY_TEST=true to enable binary tests"
	PODBOARD_BINARY_TEST=true RELEASE_ASSETS_DIR=release-assets go test -mod=vendor -v ./test -run TestBinarySmoke
	PODBOARD_BINARY_TEST=true RELEASE_ASSETS_DIR=release-assets go test -mod=vendor -v ./test -run TestBinaryStartupSmoke

test-docker: ## Test Docker functionality (requires PODBOARD_DOCKER_TEST=true)
	@echo "Testing Docker image and compose..."
	@echo "Set PODBOARD_DOCKER_TEST=true to enable Docker tests"
	PODBOARD_DOCKER_TEST=true go test -mod=vendor -v ./test -run TestDockerImage
	PODBOARD_DOCKER_TEST=true go test -mod=vendor -v ./test -run TestDockerCompose

test-k8s: ## Test Kubernetes manifests (requires PODBOARD_K8S_TEST=true)
	@echo "Testing Kubernetes manifests..."
	@echo "Set PODBOARD_K8S_TEST=true to enable K8s tests"
	PODBOARD_K8S_TEST=true go test -mod=vendor -v ./test -run TestKubernetesManifests
	PODBOARD_K8S_TEST=true go test -mod=vendor -v ./test -run TestRBACPermissions
	PODBOARD_K8S_TEST=true go test -mod=vendor -v ./test -run TestDeploymentManifest
	PODBOARD_K8S_TEST=true go test -mod=vendor -v ./test -run TestAllInOneManifest

test-install: ## Test installation script (requires PODBOARD_INSTALL_TEST=true)
	@echo "Testing installation script..."
	@echo "Set PODBOARD_INSTALL_TEST=true to enable install script tests"
	PODBOARD_INSTALL_TEST=true go test -mod=vendor -v ./test -run TestInstallScript

test-all: test test-integration ## Run all available tests (requires environment variables for comprehensive tests)
	@echo "Running comprehensive test suite..."
	@echo "Note: Set PODBOARD_*_TEST=true environment variables to enable specific test suites"
	-PODBOARD_BINARY_TEST=true RELEASE_ASSETS_DIR=release-assets go test -mod=vendor -v ./test -run TestBinarySmoke
	-PODBOARD_DOCKER_TEST=true go test -mod=vendor -v ./test -run TestDockerImage
	-PODBOARD_K8S_TEST=true go test -mod=vendor -v ./test -run TestKubernetesManifests
	-PODBOARD_INSTALL_TEST=true go test -mod=vendor -v ./test -run TestInstallScript
