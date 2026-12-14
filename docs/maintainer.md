# Maintainer Guide

This repository hosts downloads, user reports, documentation and the last open-source version of Havus. The [0.8.0 source](https://github.com/Nyetokid/Havus/tree/v0.8.0) and its [original build guide](https://github.com/Nyetokid/Havus/blob/v0.8.0/CONTRIBUTING.md) remain available. Never push a private app commit or tag here.

## Day-to-day workflow

Keep `main` protected. Branch from an up-to-date `main`, make one focused commit and open a pull request. Run `make lint test` before pushing. GitHub squash-merges after `Scan secret` and `Build & test` pass. Those checks cover the public archive only. Keep private vulnerability reporting enabled for [security reports](../SECURITY.md).

## Releases

The app is built and signed privately. Do not build new releases from the code here. For an approved version, review the public draft:

1. The target is this repository's `main`. GitHub’s automatic source archives contain the public snapshot, not the new app source.
2. The only uploaded files are `Havus-X.Y.Z.zip` and `Havus-X.Y.Z.zip.sha256`. Verify the download with `shasum -a 256 -c Havus-X.Y.Z.zip.sha256` and check the [release signature](#release-signing-certificate). Keep debug symbols private.
3. Check requirements, update steps and known limitations in both languages. Begin the Indonesian notes with `## Bahasa Indonesia`. No private links or source comparisons.

Publishing a `vX.Y.Z` release triggers **Notify website**. The website reads GitHub's latest public release, and Havus checks the website. Drafts and prereleases don't appear there. Only publish with approval.

## Release signing certificate

Havus uses a self-signed certificate, not Apple notarization. Check the unzipped app against the expected certificate for the version you downloaded. If verification fails, don't run the app.

**0.3.0 through 0.8.0:**

```sh
codesign --verify --strict --test-requirement 'identifier "id.nyetok.havus" and certificate leaf = H"9e4a60cb751d37f504f5290a9ead326f31e739b5"' Havus.app
```

**After 0.8.0:** the signing certificate changes. If you previously granted Full Disk Access, you may need to enable it once more.

```sh
codesign --verify --strict --test-requirement 'identifier "id.nyetok.havus" and certificate leaf = H"21e5ca618dab9a553cbda0e6e6323e0cb16173cf"' Havus.app
```

For crash reports through 0.8.0, see [Reading a crash report](https://github.com/Nyetokid/Havus/blob/v0.8.0/docs/maintainer.md#reading-a-crash-report).
