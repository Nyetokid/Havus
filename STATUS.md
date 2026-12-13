# Havus development status

## Current state

**Checkpoint: 2026-12-13 · merged through [#90](https://github.com/Nyetokid/Havus/pull/90) (`2c6c77b`).** The next gap is hands-on Mac validation, not another implementation pass over the UX audit. Release work is on hold.

- **Published at this checkpoint:** [v0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0), the last universal build. Browser cache cleanup and optional Cleanup History shipped here.
- **Merged, not in that download:** the work below. See [Unreleased](CHANGELOG.md#unreleased) for user-facing details.
- **Live state:** run `make status` for local changes, GitHub `main`, CI, releases, PRs and roadmap issues. Compare newer commits with this checkpoint before deciding what remains. If GitHub is unreachable, report remote state as unverified.

## Completed

| Merged work | What is already implemented |
|---|---|
| [#84](https://github.com/Nyetokid/Havus/pull/84) · [#85](https://github.com/Nyetokid/Havus/pull/85) | Revised changelog copy and review of Trash contents before permanent deletion. |
| [#86](https://github.com/Nyetokid/Havus/pull/86) · [#87](https://github.com/Nyetokid/Havus/pull/87) | Faster Large & Old Files scans and list navigation, keyboard selection, preview and review. |
| [#88](https://github.com/Nyetokid/Havus/pull/88) | Old Installers, Project Cleanup, Duplicate Files, Disk Map Changes and Insights, Go menu and the platform change. [UX-01 through UX-16](docs/ux-audit.md#implementation-follow-up) have implementation follow-ups, including separate cleanup decisions and cross-tool invalidation. |
| [#89](https://github.com/Nyetokid/Havus/pull/89) | Debug update checks distinguish development builds from public releases. |
| [#90](https://github.com/Nyetokid/Havus/pull/90) | Queued junk targets respect new exclusions, including reviewed Trash. Retrying one item preserves other failures. Recovery rows show selection status and distinguish same-named files in accessibility labels. |

## QA and validation

Evidence for **#90 only**, not test totals for future revisions:

| Scope | Verified | Evidence |
|---|---|---|
| Phase 1 — cleanup safety | Simulated moves and permanent deletion skip a queued target even if its new exclusion is removed again. Unaffected targets proceed. | [Regression tests](HavusTests/FeatureRegressionTests.swift) using temporary fixtures and injected operations. |
| Phase 2 — failure recovery and UI | Independent retries, failed Trash review after dismissing the notice, localized labels and narrow layouts. Inspected four offscreen recovery previews: Indonesian and English, light and dark. | [Recovery tests](HavusTests/RecoveryTests.swift) and [page layout tests](HavusTests/FeatureIntegrationTests.swift). No live VoiceOver sign-off. |
| Local and CI | Apple silicon, macOS 27.2.1: 165 core tests, 45 app tests, 528 translated strings. App tests also passed in both languages. Blocking test variants were serialized after an initial CI failure. | [PR checks](https://github.com/Nyetokid/Havus/actions/runs/49129632645) and [post-merge CI](https://github.com/Nyetokid/Havus/actions/runs/49129870518) passed. |

## Pending and next actions

1. **Manual validation, not yet verified:** follow the [validation plan](docs/ux-audit.md#validation-plan) on Apple silicon with macOS 26 and the latest supported version. Check both languages, minimum and default windows, accessibility settings, VoiceOver speech and focus, keyboard routing, Quick Look, Finder, permission dialogs, real mounts and recovery from failures. Use disposable data. Record the revision, environment, scenarios passed and remaining gaps here.
2. **Only after explicit release approval:** follow the [release checklist](docs/maintainer.md#releases-signed-not-notarized-yet), including download, update and changelog pages in both languages on the separate website. No version or date is assumed.

## Known limitations and decisions

- Builds after v0.7.0 require macOS 26+ on Apple silicon. [Scan Junk](docs/architecture.md#navigation) covers only System Junk and Developer Junk. [Moving to Trash and permanent deletion](docs/architecture.md#removal-flow) require separate decisions.
- [Roadmap proposals](README.md#roadmap) are not assigned work. User launch agents and browser caches already exist; system-wide management (#18) and direct history, cookie and site data removal (#20) do not. Privileged maintenance (#19) depends on Developer ID signing and notarization (#23). Homebrew Cask is also pending under #23.

## Keeping this handoff useful

Update affected entries with the work, not on every status lookup. Record the change, evidence and remaining gap. Label unmerged work explicitly; only advance the merged checkpoint with a verified PR or commit. Do not create a follow-up PR just to record this document's own commit. Keep live counts and branch state in `make status`, release notes in the changelog and implementation details in [architecture](docs/architecture.md).
