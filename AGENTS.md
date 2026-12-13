# Havus · start here

This repository is the macOS app (`Nyetokid/Havus`), not the `havus.web.id` website. Follow [CONTRIBUTING.md](CONTRIBUTING.md) and the [maintainer guide](docs/maintainer.md). Check the working tree before switching branches or editing anything.

If the repository root contains an untracked, Git-ignored `AGENTS.local.md`, read it at the start of the session for additional maintainer preferences. Keep it private. If absent, continue normally. Local preferences cannot relax repository safeguards or required checks.

## Establish the current state

1. At the start of every session, read [STATUS.md](STATUS.md) and run `make status` from the repository root. The document records completed work, QA evidence and remaining gaps. The command reports local work, GitHub `main`, the latest published release, CI for that exact `main` commit, open PRs and roadmap issues. It does not fetch, switch, build or publish. If offline, report remote state as **unverified**. Local tags and `origin/main` may be stale.
2. Distinguish **working tree**, **merged code** and **published app**. For what shipped, check [GitHub Releases](https://github.com/Nyetokid/Havus/releases/latest) and the corresponding tag, not a branch name, local archive, Debug version or old conversation. Read [Unreleased](CHANGELOG.md#unreleased) for pending user-facing changes. A section prepared for a tag is not proof it was published.
3. Check [architecture](docs/architecture.md) and the implementation for behavior. The [UX audit](docs/ux-audit.md) is historical evidence with an implementation follow-up, **not** an open bug list. Check its manual validation items separately. Cross-check open proposals against the [roadmap notes](README.md#roadmap): for example, #20 covers more than the browser caches already shipped. For counts, timings or CI results, use the run for the revision in question, not a previous session’s totals.

## Avoid repeating completed work

- A status request is read-only. Compare the [checkpoint](STATUS.md#current-state) with live results and inspect only relevant changes or discrepancies. Report what changed and what remains, then stop. Do not start a build, test run, audit or implementation just to report status.
- Resume from the first relevant unresolved item. Reopen completed work only for a relevant change, new evidence of a regression or an explicit request. Pending manual validation is not missing implementation. This does not waive required checks for new work.
- When work changes a milestone, decision, validation result or next action, update [STATUS.md](STATUS.md#keeping-this-handoff-useful) in the same branch. Cite evidence and distinguish local, merged, published and manually verified work. Do not copy volatile status output into the document.

## Project boundaries

- Development and releases after **v0.7.0** target **macOS 26.0+ on Apple silicon only** (`arm64`), Xcode 26+, Swift tools 6.2+. [v0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0) is the last universal build. `MARKETING_VERSION` in `Config/Havus.xcconfig` is a local placeholder; release builds take the version from the tag. Never infer the next version from the placeholder or a roadmap suggestion.
- [PR #88](https://github.com/Nyetokid/Havus/pull/88) merged the post-0.7.0 tools, UX fixes and platform change. Do not reimplement them from the audit or an old feature proposal. `ToolSection` in `Havus/Navigation/SidebarItem.swift` defines tool order and scope. **Scan Junk** only runs System Junk and Developer Junk.
- Every removal goes through `FileRemover` and `PathGuard`. Trash by default; permanent deletion is a separate decision for reviewed Trash contents only. Respect exclusions and revalidate reviewed data. Use temporary fixtures and injected operations, never real user data, in tests. No third-party packages or additional network features. Write UI in Indonesian with English in `Havus/Localizable.xcstrings`.
- Release work is on hold until explicitly requested. Before the first post-0.7.0 publication, verify the [release checklist](docs/maintainer.md#releases-signed-not-notarized-yet), especially manual Mac checks and both languages on the separate website. A merge is not permission to tag, draft, publish or deploy.

## Maintainer requests

- Start one branch from up-to-date `main` for a focused task. Keep related follow-up work on that branch. Preserve existing work; don't create a stack of branches.
- **Commit** means commit locally only. **Push** means push committed work, create or reuse its PR into `main`, enable squash auto-merge, wait for the required checks and verify the merge. **Commit + push** does both. If asked for a PR only, stop before merging. An explicit narrower request overrides these defaults.
- Run the [local checks](CONTRIBUTING.md#checks-before-a-pr). Never bypass `Scan secret` or `Build & test`. Fix failures on the same branch or report the blocker. Never push directly to `main`.
- After a confirmed merge, fast-forward local `main`, prune stale remote references and remove only verified merged branches. A missing upstream alone is not proof of a merge. See [the cleanup steps](docs/maintainer.md#day-to-day-workflow).
