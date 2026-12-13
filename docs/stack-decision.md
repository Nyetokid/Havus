# Stack decision

This record describes the source on `main`. For public builds, check [GitHub Releases](https://github.com/Nyetokid/Havus/releases/latest) and the corresponding tag. For implementation details, read [architecture.md](architecture.md).

## Decision

Havus is a native macOS app built with Swift, SwiftUI and AppKit. It has no third-party package dependencies. The app handles selection and presentation; the local `HavusCore` package owns scanning, validation, removal and storage calculations.

The original choice (November 2026) favored native controls, direct access to macOS APIs and a small dependency surface over a web runtime or a cross-platform bridge. Tauri, Electron and Flutter would add another toolchain or runtime while still requiring native integration for much of the work. The trade-off is deliberate: Havus targets Macs, and development requires Xcode. Historical measurements of early binaries are not current size, memory or performance budgets.

## Platform contract

| Area | Decision | Source of truth |
|---|---|---|
| OS | macOS 26.0 Tahoe or later | [Build settings](../Config/Havus.xcconfig), [project](../Havus.xcodeproj/project.pbxproj) and [package](../Packages/HavusCore/Package.swift) |
| CPU | Apple silicon only (`arm64` app) | `ARCHS`, the compile guard in [HavusApp.swift](../Havus/HavusApp.swift) and [product verification](../scripts/check-platform.sh) |
| Compiler | Xcode 26+, Swift tools 6.2+, Swift 6 language mode | `swift-tools-version` is the package toolchain floor, not `SWIFT_VERSION` or the macOS deployment target |
| UI | SwiftUI, Observation and AppKit; Indonesian source with English translations | [SidebarItem.swift](../Havus/Navigation/SidebarItem.swift), [string catalog](../Havus/Localizable.xcstrings) |
| Tests | Swift Testing for the core and the Debug app host | `make test` and `make test-app` |
| Distribution | Outside the App Store, App Sandbox off, Hardened Runtime on in normal builds | [Configuration](../Config/Havus.xcconfig) and [release workflow](../.github/workflows/release.yml) |

The change in [PR #88](https://github.com/Nyetokid/Havus/pull/88) sets one supported OS and CPU baseline for development, CI and releases after 0.7.0. It does not change existing downloads. **0.7.0 is the final universal release**, not the deployment target for new work. Do not add Intel or pre-Tahoe compatibility paths by default. An SDK version, a runner update or an intermediate architecture is not a change to product support. Check the final app, not build directory names.

## Why these APIs

- **File management:** Foundation and Darwin provide allocated sizes and identity checks. All user cleanup goes through `FileRemover` and `PathGuard`. The default is Trash; permanent deletion is a separate decision confined to reviewed Trash contents. Read-only Disk Map snapshots are not removal plans.
- **Search and comparison:** Spotlight `MDQuery` with a folder fallback for Large & Old Files; CryptoKit SHA-256 and a final byte comparison for Duplicate Files. Quick Look lets users inspect files. APFS sharing means a size is not a promise of free space.
- **System integration:** AppKit handles Finder, folder selection and running apps. System tools check attached disk images (`hdiutil`), tracked project output (`git ls-files`) and user launch agents (`launchctl`). Service Management reads the Login Items switch. The app does not run project build or installation scripts.
- **Local data:** preferences, opt-in cleanup summaries, exclusions and the saved disk map serve different purposes. The map can contain names and sizes, including excluded items; cleanup summaries do not. See [Disk Map](architecture.md#disk-map) and [Cleanup History](architecture.md#cleanup-history).
- **Network:** `URLSession` contacts `havus.web.id` for version checks. The old opt-in GitHub API implementation was replaced in 0.5.0. The welcome flow offers manual or automatic checks. Counted checks use `/v1/check`; uncounted ones use `/v1/latest`. The app neither downloads nor installs updates. See [Update check](architecture.md#update-check) for the fields and Debug behavior.

## Build, CI and distribution

- [`make setup`](../scripts/bootstrap.sh) verifies the development host and enables local Git hooks. The [pre-commit hook](../.githooks/pre-commit) blocks sensitive files and runs gitleaks if installed. CI runs on PRs and pushes to `main`, not every branch push. Its required checks are **Scan secret** and **Build & test**. The app job uses `macos-26`; the secret scan uses Ubuntu. See [ci.yml](../.github/workflows/ci.yml).
- [Platform verification](../scripts/check-platform.sh) checks the host, then, when supplied an app, checks for one `arm64` slice and minimum OS 26.0 in both Info.plist and Mach-O. `make build` checks Debug, the packaging script checks the release app. `make test-app` disables Hardened Runtime only for its separate Debug test host.
- The release workflow packages a signed app in a ZIP and provides a checksum and debug symbols. Self-signing gives a consistent app identity but is **not** Apple notarization. The Debug bundle ID is separate. See [maintainer.md](maintainer.md#release-signing-certificate) for signing and the [release checklist](maintainer.md#releases-signed-not-notarized-yet) for publishing.
- Developer ID signing, notarization and Homebrew Cask are tracked in [#23](https://github.com/Nyetokid/Havus/issues/23). The [privileged helper proposal](architecture.md#root-helper-plan-next-phase) depends on that work. Neither a root helper nor automatic installation of updates is part of the current app. These are not release commitments.

## Maintaining this decision

Update the project, package, platform check, CI, release workflow, contributor requirements and both languages of the README together when the supported baseline changes. Record the compatibility boundary in [Unreleased](../CHANGELOG.md#unreleased) and coordinate the separate website before publication. For changes to permissions, network behavior, data retention or removal policy, update the relevant architecture section and tests in the same PR. For reference projects, follow the [licensing rules](../CONTRIBUTING.md#licensing).
