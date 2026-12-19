# Maintainer Guide

This repository hosts downloads, user reports, documentation and the last open-source version of Havus. The [0.8.0 source](https://github.com/Nyetokid/Havus/tree/v0.8.0) and its [original build guide](https://github.com/Nyetokid/Havus/blob/v0.8.0/CONTRIBUTING.md) remain available. Never push a private app commit or tag here.

## Day-to-day workflow

Commit documentation changes on an up-to-date `main` and push them there: the ruleset "Protect main" lets the organization's owners push without a pull request, and "main only moves forward" refuses a force push or deletion from anyone. A pull request from someone else is squash-merged once `Scan secret`, `Check app code` and `Title and description` pass. The 0.8.0 archive never changes, so CI no longer builds it. Keep private vulnerability reporting enabled for [security reports](../SECURITY.md).

App code after 0.8.0 stays private. `scripts/check-app-code.sh` refuses a commit after 0.8.0 that changes anything but the files it allows (documentation, policies, `.github` and `.githooks`), or that doesn't build on public `main`. Run `make setup` once in a new clone: the pre-push hook then runs the check before anything leaves the Mac, and refuses tags, which only GitHub Releases create here. GitHub can't refuse a push to a public repository, so `Check app code` also runs on every push and pull request and once a day. If it fails on GitHub, the code is public already: delete the branch or tag at once and treat what it held as published.

Commit as `Debi Kurnia <debi@elysiumx.org>`, set in this clone with `git config user.name` and `git config user.email`. The pre-commit and pre-push hooks run `scripts/check-private-data.sh`, which refuses another identity, a home-folder path, an email address other than the project's, and the strings in `~/.config/havus/private-patterns`, the one list every Havus clone on the Mac reads. Before a push, gitleaks also scans the new commits, since rebase and cherry-pick skip the pre-commit hook. Without gitleaks (`brew install gitleaks`) or the list, the hooks refuse every commit and push and say so. On GitHub, `Scan secret` runs the same check on new commits that never went through the hooks, and `Title and description` checks each pull request's text, both with the list from the `HAVUS_PRIVATE_PATTERNS` secret. The pre-push hook updates that secret by itself after the list changes.

## Releases

The app is built and signed privately. Do not build new releases from the code here. For an approved version, review the public draft:

1. The target is this repository's `main`. GitHub’s automatic source archives contain the public snapshot, not the new app source.
2. The only uploaded files are `Havus-X.Y.Z.zip` and `Havus-X.Y.Z.zip.sha256`. Verify the download with `shasum -a 256 -c Havus-X.Y.Z.zip.sha256` and check the [release signature](#release-signing-certificate). Keep debug symbols private.
3. Check requirements, update steps and known limitations in both languages. Begin the Indonesian notes with `## Bahasa Indonesia`. No private links or source comparisons.
4. The notes never pass through Git, so check them as they stand in the draft, both languages, and publish only once they pass:

   ```sh
   gh release view vX.Y.Z --json body --jq .body > /tmp/havus-notes.md
   scripts/check-private-data.sh text /tmp/havus-notes.md
   ```

Publishing a `vX.Y.Z` release triggers **Notify website**. The website reads GitHub's latest public release, and Havus checks the website. Drafts and prereleases don't appear there. Only publish with approval. Once a `vX.Y.Z` tag exists, the ruleset "Release tags stay put" keeps anyone from moving or deleting it.

## Release signing certificate

Since 0.3.0 the official app has used the same self-signed certificate to preserve Full Disk Access across updates. This is not Apple notarization. Check an unzipped build with:

```sh
codesign --verify --strict --test-requirement 'identifier "id.nyetok.havus" and certificate leaf = H"9e4a60cb751d37f504f5290a9ead326f31e739b5"' Havus.app
```

For crash reports through 0.8.0, see [Reading a crash report](https://github.com/Nyetokid/Havus/blob/v0.8.0/docs/maintainer.md#reading-a-crash-report).
