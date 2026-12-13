# Havus maintainer workflow

Follow `CONTRIBUTING.md` and `docs/maintainer.md`. These defaults apply to maintainer requests in this repository unless the user explicitly asks for a different scope.

- Start one branch from an up-to-date `main` for a task. Keep related follow-up work on that branch, not a stack of branches.
- **Commit** means commit locally only. **Push** means push the committed work, create or reuse its PR into `main`, enable squash auto-merge, wait for the required checks and verify the merge. **Commit + push** does both. If the user asks for a PR only, stop before merging.
- Never bypass `Scan secret` or `Build & test`. If blocked, fix the issue on the same branch or report the blocker. Never push directly to `main`.
- After a confirmed merge, fast-forward local `main`, prune stale remote references and remove only verified merged branches. Preserve uncommitted work and unmerged commits. A missing upstream alone is not proof of a merge.
- A merge is not a release. Do not tag, draft, publish or deploy a release without explicit approval.
