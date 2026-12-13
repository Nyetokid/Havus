# Maintainer Guide

## Session and release status

Start with [AGENTS.md](../AGENTS.md), the [development handoff](../STATUS.md) and `make status`. The command runs only read operations against the checkout and `Nyetokid/Havus` on GitHub. It needs `gh` for remote results. A failed lookup means **unknown**, not that there are no releases or tasks. Check `git status -sb` before switching branches. Do not use `git sync` as a status check: it switches branches and updates `main`.

| Question | Check |
|---|---|
| What has shipped? | [Latest public release](https://github.com/Nyetokid/Havus/releases/latest), `gh release view`, and the tagged source. A local ZIP, an open draft, a tag alone or the value in the xcconfig is not sufficient. |
| What's merged? | The GitHub `main` SHA and its own CI run. A successful PR run is not the post-merge run. Compare the release tag to `origin/main` after fetching. |
| What’s still in development? | Local changes, open PRs, [Unreleased](../CHANGELOG.md#unreleased), and any versioned section prepared but not yet published. Never infer a planned release number or date. |
| What’s still open? | [Roadmap issues](https://github.com/Nyetokid/Havus/issues?q=is%3Aissue+is%3Aopen+label%3Aroadmap) plus their latest comments, [implemented behavior](architecture.md) and the [manual validation plan](ux-audit.md#validation-plan). An issue may cover both delivered and deferred work. |

For a status-only request, compare the [recorded checkpoint](../STATUS.md#current-state) with the GitHub `main` SHA from `make status`. If both commits are available locally, `git log --oneline <checkpoint>..<github-main-sha>` shows subsequent merges. Otherwise consult GitHub or report the gap as unverified. Report local edits separately. Do not rerun completed QA or treat the historical UX audit as a backlog. Test totals and benchmarks apply only to the tested revision; ignored `build/` artifacts are not current evidence.

When the work changes what the next session should do, [update the handoff](../STATUS.md#keeping-this-handoff-useful) alongside it. Record manual checks separately from automated coverage. Always run the [required checks](../CONTRIBUTING.md#checks-before-a-pr) before a PR.

## Repository settings

These are the intended settings for [Nyetokid/Havus](https://github.com/Nyetokid/Havus). Verify live rules with `gh api repos/Nyetokid/Havus/rules/branches/main` and repository settings with `gh api repos/Nyetokid/Havus` before relying on them:

- **Secret scanning** with **push protection**
- **Private vulnerability reporting** (used by [SECURITY.md](../SECURITY.md))
- **Dependabot alerts** and **Dependabot security updates**
- **Squash merging** only (merge commits and rebase merging are off), with **auto-merge** allowed
- **Automatically delete head branches** after a merge
- **Ruleset "Protect main"** on the default branch:
  - pull request required, with 0 approvals so the maintainer can merge their own PRs, and squash as the only merge method
  - required status checks `Scan secret` and `Build & test`, accepted only from GitHub Actions
  - no force pushes, no branch deletion, no bypass

## Git identity

This repository uses a local identity, separate from the global Git config:

```sh
git config user.name   # Debi Kurnia
git config user.email  # debi@elysiumx.org
```

For the maintainer’s clone only, verify the local identity before committing. Contributors should use their own identities. Run `make setup` and `git config --local fetch.prune true`. Check `git config --show-origin --get alias.sync` before using an existing alias: replace older variants that delete branches with missing upstreams. The local shortcut used below is:

```sh
git config --local alias.sync '!test -z "$(git status --porcelain)" && git fetch --prune origin && git switch main && git merge --ff-only origin/main'
```

GitHub signs the squash commits on `main`, so they show as **Verified**. To sign the commits on your branches too, use an SSH or GPG key registered on your account (`git config commit.gpgsign true`).

## Day-to-day workflow

Use one working branch per focused change. Continue related work on it until the PR lands; do not create a new branch for each development stage. Local commits can be checkpoints. GitHub squash-merges the PR into one commit on `main`. See [Commit messages](../CONTRIBUTING.md#commit-messages).

For maintainer requests to an agent, **commit** stops after the local commit. **Push** means the whole delivery flow below, including the PR, required checks, squash-merge and verified cleanup. **Commit + push** does both. Explicit requests to stop at a push or PR override that default. These are workflow conventions, not changes to what `git push` does.

```sh
git sync
git switch -c fix/short-description
# ...work and commit locally on this branch...
make lint test test-app build
./scripts/check-strings.sh
./scripts/release-notes.sh > /dev/null
git diff --check
branch=$(git branch --show-current)
head=$(git rev-parse HEAD)
git push -u origin HEAD
# Reuse an existing open PR for this head. Only create one when this list is empty.
gh pr list --state open --base main --head "$branch"
# gh pr create --base main --head "$branch"
# For a push request (not a PR-only request), use the verified PR number:
gh pr merge "${pr:?Set pr to the verified PR number}" --auto --squash \
  --match-head-commit "$head" --author-email "$(git config user.email)"
```

- `git sync` fast-forwards `main` and prunes stale remote references. It does not delete local branches. Do not switch branches over uncommitted work.
- Auto-merge is a request, not confirmation. Monitor `gh pr checks <number> --watch`, then verify `gh pr view <number> --json state,headRefOid,mergeCommit` reports `MERGED` with the expected head. GitHub deletes the remote branch after merging.
- Run `git sync` again. Check the merge commit is on `main` and the local branch still points to the verified PR head. For a squash, compare the branch tree to the merge commit (`git diff --quiet <head> <merge>`). If they differ, investigate before deleting anything. Preserve unpublished work, branches in other worktrees and anything you cannot verify. Never delete a branch solely because its upstream is gone.
- Delete the verified local work branch, then check `git status -sb` and `git branch -vv`. Aim for only `main` when there is no other work in progress. Do not create a tag or release unless explicitly requested.

If a check fails, inspect it and push a follow-up commit to the same branch. Recheck auto-merge for the new head. Never bypass the required checks. For a multi-commit PR, use `--subject "... (#N)"` and `--body` to describe the combined change.

## Releases (signed, not notarized yet)

**Stop here unless the maintainer has explicitly approved a release.** A push, green CI or merge is not release approval. Confirm the version with the maintainer. For the first release after 0.7.0, run the [manual validation plan](ux-audit.md#validation-plan) on Apple silicon, including macOS 26 and a newer supported macOS. Record what was tested and what remains unverified.

1. Make sure `main` is green in CI. All releases after 0.7.0 require Apple silicon and macOS 26 Tahoe or later. Before publishing the first such release, check both languages on the separate havus.web.id download, update and changelog pages. Put the requirements before the download link and point unsupported Macs to [0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0). Existing clients may still announce a newer version: the old check does not send CPU architecture, and manual checks may send no OS version either. Do not treat a notification as proof of compatibility.
2. In a pull request, [edit the notes for readers](#editing-release-notes), then rename "Unreleased" in `CHANGELOG.md` to `## [X.Y.Z] - YYYY-MM-DD`. Start a new empty "Unreleased" section above it. At the bottom, point the `[Unreleased]` link at the new tag and add a compare link for the new version. CI checks that the section and its compare link are there. Preview the new **versioned** section with `scripts/release-notes.sh X.Y.Z` (substitute the approved number). Without an argument, the script reads the first versioned section, not Unreleased.
3. Once it's merged, create and push a version tag on `main`:

   ```sh
   git sync
   git tag -a vX.Y.Z -m "Havus X.Y.Z"
   git push origin vX.Y.Z
   ```

4. The **Release** workflow runs in the `release` environment. It takes the version's section from `CHANGELOG.md` for the notes, imports the [release certificate](#release-signing-certificate), builds an arm64-only app signed with it, verifies the minimum macOS version in Info.plist and Mach-O with `scripts/check-platform.sh`, and creates a **draft release** with `Havus-X.Y.Z.zip`, `Havus-X.Y.Z.zip.sha256` and `Havus.app.dSYM.zip`, the debug symbols for [reading crash reports](#reading-a-crash-report). It stops if the changelog section, its compare link or the certificate is missing, or if the app doesn't match the certificate.
5. Review the draft. State the macOS 26+ and Apple silicon requirements at the top of both languages. Before **Full Changelog**, add the update steps, known limitations and `## Bahasa Indonesia`. Preview both languages before publishing. havus.web.id shows the Indonesian section on its own, separate from the English notes.

If the workflow stops before the draft, inspect the failed run. Retry a transient failure on the same revision. A code or changelog change requires a PR and a new release decision. Do not move or delete a published tag or reuse a version silently.

Publishing, editing, unpublishing or deleting a public release can trigger [Notify website](../.github/workflows/notify-website.yml), which requests a rebuild in the separate `debikurnia/Havusweb` repository. A merge to the app's `main` does not publish the app or update the website. Verify the website after publication. Havus reads the version from havus.web.id when a check runs; delivery depends on the site, the app being opened or activated and the user's settings. Use `vX.Y.Z` tags so changelog anchors match. The [update check](architecture.md#update-check) does not install anything.

The release workflow takes the marketing version from the tag and the build number from the workflow run. Do not bump `MARKETING_VERSION` for routine work. For local validation use `make build` and `make test-app`; `make release VERSION=X.Y.Z` is for an approved packaging rehearsal and replaces `build/release/`. A local package is ad-hoc signed unless a signing keychain is explicitly supplied.

### Editing release notes

Read the [changelog entries](../CONTRIBUTING.md#writing-the-changelog) together. Group changes that belong to the same task, even if they came from different PRs. Open with the change you'd tell someone about first. If a small fix already says it all, skip the recap.

Write the Indonesian notes from scratch using the same facts. Use the [names people see in the app](../CONTRIBUTING.md#glossary). There's no need to copy the English headings, sentence order or last release's opening. For example, instead of announcing “Havus 0.7.0 menambahkan Riwayat Pembersihan”, explain what it's for:

> Mau lihat kapan terakhir kali kamu bersih-bersih? Buka **Kelola → Riwayat Pembersihan**. Havus baru mulai mencatat setelah kamu nyalain fitur ini. Yang disimpan di Mac kamu cuma 50 ringkasan terakhir, tanpa nama file atau lokasi.

Read each language on its own. Can someone tell how to update and what to watch out for without switching languages? Check the version, download names, commands, permissions and warnings against this release before publishing.

## Release signing certificate

macOS ties Full Disk Access to an app's *designated requirement*. An ad-hoc signature changes with every build, so users had to turn the permission on again after every update. Since 0.3.0, every release is signed with the same self-signed certificate, so the requirement stays the same and the permission survives updates:

```
identifier "id.nyetok.havus" and certificate leaf = H"9e4a60cb751d37f504f5290a9ead326f31e739b5"
```

It doesn't replace notarization: macOS still blocks the first launch of each downloaded version until the user clicks **Open Anyway**.

| Certificate | |
|---|---|
| Common name | Havus Release Signing |
| SHA-1 | `9e4a60cb751d37f504f5290a9ead326f31e739b5` |
| SHA-256 | `4fd1005daf81b64ff4e8f10727a238f34cd6ba26f2c374d7cb6f3b1d823ebf4d` |
| Valid | November 5, 2026 to November 5, 2046 |
| Key | RSA 3072 |

**Where it lives:**

- On GitHub, in the `release` environment, which only tags matching `v*.*.*` can use: `HAVUS_SIGNING_P12_BASE64` (the `.p12` file in base64) and `HAVUS_SIGNING_P12_PASSWORD`.
- In the maintainer's password manager: the `.p12` file and its password. This is the only backup.
- Nowhere else. Never commit it (the pre-commit hook blocks `.p12` files anyway), and never paste it into an issue, a chat or a CI log.

To restore the secrets from the backup:

```sh
base64 -i havus-release-signing.p12 | tr -d '\n' | gh secret set HAVUS_SIGNING_P12_BASE64 --env release
gh secret set HAVUS_SIGNING_P12_PASSWORD --env release < havus-release-signing-password.txt
```

To sign a release on your Mac, for example while GitHub Actions is down:

```sh
HAVUS_SIGNING_P12_BASE64="$(base64 -i havus-release-signing.p12 | tr -d '\n')" \
HAVUS_SIGNING_P12_PASSWORD="$(cat havus-release-signing-password.txt)" \
  scripts/import-signing-certificate.sh /tmp/havus-signing.keychain-db
HAVUS_SIGNING_KEYCHAIN=/tmp/havus-signing.keychain-db make release VERSION=X.Y.Z
security delete-keychain /tmp/havus-signing.keychain-db
```

**Never change it.** `scripts/build-release.sh` pins the SHA-1 above and refuses any other certificate, because a new one makes every user turn Full Disk Access on once more. Replace it only when you have to:

- **The key is lost:** create a new certificate, update `RELEASE_CERT_SHA1` in `scripts/build-release.sh` and this section, and say so in the release notes.
- **The key leaks:** do the same right away and warn users. Anyone with the key can sign an app that macOS treats as Havus, Full Disk Access included, and a self-signed certificate can't be revoked.

To create a replacement, use macOS's own `/usr/bin/openssl` (LibreSSL), because `security import` can't read a `.p12` from OpenSSL 3 unless it's exported with `-legacy`:

```sh
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7305 -nodes \
  -keyout key.pem -out cert.pem -subj "/CN=Havus Release Signing" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Havus Release Signing" \
  -out havus-release-signing.p12
```

Then delete `key.pem`.

**Debug builds** use the bundle ID `id.nyetok.havus.debug` and show up as *Havus Debug*. When an app with the release bundle ID but a different signature runs, macOS switches off the Full Disk Access of the installed Havus, so `id.nyetok.havus` is for releases only.

## Upgrading to notarization

Do this once there's an Apple Developer Program membership ($99/year).

1. Create a **Developer ID Application** certificate and an **App Store Connect API key** (for `notarytool`).
2. Store them as **GitHub Secrets**, never in the repository:
   - `MACOS_CERTIFICATE_P12` (base64) and `MACOS_CERTIFICATE_PASSWORD`
   - `NOTARY_API_KEY_P8` (base64), `NOTARY_API_KEY_ID` and `NOTARY_API_ISSUER_ID`
3. In the workflow, import the certificate into a temporary keychain like the release certificate today, then change `scripts/build-release.sh` to sign with the Developer ID (`--options runtime`) instead, run `xcrun notarytool submit --wait`, and `xcrun stapler staple`.
4. Submit the app to Homebrew Cask. Optionally add Sparkle for auto-updates with an EdDSA-signed appcast.

After this, macOS no longer blocks the first launch. Moving from the self-signed certificate to a Developer ID changes the designated requirement once, so users turn Full Disk Access on one more time; say so in those release notes.

## Reading a crash report

When Havus crashes, macOS writes a report to `~/Library/Logs/DiagnosticReports/` on the user's Mac, named like `Havus-2026-11-08-201402.ips`, and later moves it into the `Retired` folder there. Apple passes crash reports on only to developers of App Store and TestFlight apps, so a report reaches you only when the user sends it. Havus offers that at its next launch, and the user attaches the report to a GitHub issue or an email as `Havus-2026-11-08-201402.ips.txt`, with their home folder written as `~` (see [Crash reports](architecture.md#crash-reports)). The symbolicator below reads that file as it is. Next to it comes `Havus-log-<date>.txt`, Havus's own [log](architecture.md#logging) lines from the three hours before the crash, which tell what it was doing.

Release builds are stripped, so the report shows Havus's own code only as offsets into the binary. Every release after 0.3.0 comes with `Havus.app.dSYM.zip`, the debug symbols that turn those offsets into function names and line numbers. A dSYM fits only the build it came from, because the report names the binary by its UUID, and `scripts/build-release.sh` checks that the two match. 0.3.0 and earlier have no dSYM.

The report's first line has the version (`"app_version"`). Download that release's dSYM, symbolicate the report with the script that comes with Xcode, and open the result in Console:

```sh
gh release download vX.Y.Z --repo Nyetokid/Havus --pattern Havus.app.dSYM.zip --dir /tmp/havus-X.Y.Z
ditto -x -k /tmp/havus-X.Y.Z/Havus.app.dSYM.zip /tmp/havus-X.Y.Z
python3 "$(xcode-select -p)/../SharedFrameworks/CoreSymbolicationDT.framework/Versions/A/Resources/CrashSymbolicator.py" \
  -d /tmp/havus-X.Y.Z/Havus.app.dSYM -o Havus-symbolicated.ips Havus-2026-11-08-201402.ips
open -a Console Havus-symbolicated.ips
```

## Routine

- Review Dependabot PRs (GitHub Actions versions).
- Run `make scan` before every release.
- A runner change does not change the support policy. Keep the [platform contract](stack-decision.md#platform-contract), configuration, CI, app checks and guides aligned when the maintainer changes the baseline.
- When behavior changes, update both README languages, architecture, glossary, templates and Unreleased as applicable. Keep published changelog sections historical. Never hard-code a rolling branch count, test total or current version into session guidance.
- Run `scripts/download-stats.sh` once a week. It appends each asset's download count to `../Havus-stats/download-stats.csv`, outside the repo. GitHub keeps only the running total, so the history exists only if it's recorded.
- See how many Macs use Havus with `curl -s https://havus.web.id/v1/stats`. The website's `docs/stats.md` says how to read the numbers.
