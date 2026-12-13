# Havus: shortcuts for everyday tasks. Run `make` to list them.

PROJECT    := Havus.xcodeproj
SCHEME     := Havus
DERIVED    := build/DerivedData
APP        := $(DERIVED)/Build/Products/Debug/Havus.app
CORE       := Packages/HavusCore
SWIFT_SRC  := Havus HavusTests $(CORE)/Sources $(CORE)/Tests $(CORE)/Package.swift scripts/render-icon.swift \
              scripts/check-strings.swift

.DEFAULT_GOAL := help
.PHONY: help status setup open build run test test-app strings lint format scan icon release clean

help: ## List available commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  make %-8s %s\n", $$1, $$2}'

status: ## Compare this checkout with GitHub main, the published release, CI, PRs and roadmap (read-only)
	@bash scripts/project-status.sh

setup: ## Install git hooks and check tools (run once after cloning)
	@./scripts/bootstrap.sh

open: ## Open the project in Xcode
	open $(PROJECT)

build: ## Build the app (Debug) into ./build
	xcodebuild build -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED) -quiet
	./scripts/check-platform.sh "$(APP)"

run: build ## Build and launch the app
	open $(APP)

test: ## Run the HavusCore unit tests
	swift test --package-path $(CORE)

# An ad-hoc signed test host needs to load XCTest's bundle. Keep it separate from the normal hardened builds.
test-app: ## Run the app state tests in the Debug host
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath build/AppTests -only-testing:HavusTests \
		ENABLE_HARDENED_RUNTIME=NO -quiet

strings: build ## Add new UI strings to the string catalog and check that each has English
	./scripts/check-strings.sh --write

lint: ## Check code formatting
	xcrun swift-format lint --recursive $(SWIFT_SRC)

format: ## Format the code
	xcrun swift-format format --in-place --recursive $(SWIFT_SRC)

scan: ## Scan Git history and the working tree for secrets (needs gitleaks)
	gitleaks git --redact --no-banner .
	gitleaks dir --redact --no-banner .

icon: ## Render the app icon PNGs from design/AppIcon.svg and AppIcon-small.svg
	swift scripts/render-icon.swift

release: ## Build a local zip for an approved version: make release VERSION=X.Y.Z
	@test -n "$(VERSION)" || (echo "Usage: make release VERSION=X.Y.Z" && exit 1)
	./scripts/build-release.sh $(VERSION)

clean: ## Remove the build folder
	rm -rf build
