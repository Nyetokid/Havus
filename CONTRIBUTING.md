# Contributing to Havus

This guide is for the source on `main`, not necessarily the [published app](https://github.com/Nyetokid/Havus/releases/latest). See [Unreleased](CHANGELOG.md#unreleased) for changes in development and [AGENTS.md](AGENTS.md) for the maintainer’s session workflow.

Issues and pull requests in English are preferred. Bahasa Indonesia is welcome too.

## Setup

Requirements: an Apple silicon Mac running macOS 26 Tahoe or later, a native arm64 terminal and Xcode 26+ (Swift 6.2+). These are the supported development and test platforms for builds after 0.7.0. Optional but recommended: `gitleaks` (`brew install gitleaks`).

```sh
git clone https://github.com/Nyetokid/Havus.git
cd Havus
make setup    # checks the host and enables hooks; the secret scan needs gitleaks
make status   # read-only local and GitHub status; needs gh for live data
make build    # builds the app and verifies arm64-only and macOS 26.0 minimum
make test     # runs the HavusCore unit tests
make test-app # runs the app state tests in the Debug host
make run      # builds and launches the app (or open Havus.xcodeproj and press ⌘R)
```

Run `make` to list all commands. You **don't need an Apple Developer account**: builds are ad-hoc signed ("Sign to Run Locally") by default.

### Local signing (optional, but makes life easier)

macOS ties the **Full Disk Access** permission to the app's signature. Ad-hoc builds get a new signature on every build, so the permission keeps resetting. To keep it:

1. `cp Config/Local.xcconfig.example Config/Local.xcconfig`
2. Set `DEVELOPMENT_TEAM` to your Team ID. A free Apple ID works; you'll find it in Xcode → Settings → Accounts.

`Config/Local.xcconfig` is gitignored, so your Team ID never gets committed.

Debug builds use their own bundle ID, `id.nyetok.havus.debug`, and show up as **Havus Debug** in System Settings. They have their own Full Disk Access entry and settings, so they never switch off the permission of a Havus release installed on the same Mac.

## Project layout

```
Havus/                  SwiftUI app: views, state and the UI copy (Indonesian, with English)
HavusTests/             Debug-host tests for state, integration, navigation, UX and regressions
Packages/HavusCore/     Core logic: scanning, cleanup rules, PathGuard, removal (+ tests)
Config/                 Build settings (xcconfig)
design/                 App icon source (SVG), rendered to PNGs by make icon
docs/                   Architecture, stack decision, maintainer guide and historical UX audit
scripts/                Session status, platform check, bootstrap, release tools, strings, icon and statistics
.githooks/              Pre-commit hook
.github/                CI, release and website workflows, issue and PR templates
```

See [docs/architecture.md](docs/architecture.md) for details.

## Golden rules: protect user data

1. **Every user-file removal goes through `FileRemover` and `PathGuard`.** Never call `FileManager.removeItem` or `trashItem` directly in app code. Honor exclusions and revalidate the reviewed data before a move.
2. **Trash by default.** Permanent deletion requires a separate confirmation and only applies to reviewed Trash contents. Never fall back to permanent deletion when a move fails.
3. **Keep reviews independent.** Scan Junk covers System Junk and Developer Junk only. A new cleanup tool must handle exclusions, cancellation, changed items, partial results and [cross-tool invalidation](docs/architecture.md#synchronization-and-recovery). Keep paths and names out of Cleanup History. Disk Map is read-only and has its own [retention rules](docs/architecture.md#disk-map).
4. **No new network access or tracking.** The app only checks for updates at havus.web.id, automatically or manually. The site counts eligible checks without a device ID. See [Update check](docs/architecture.md#update-check). Don't add telemetry, uploads or third-party SDKs.
5. **Zero third-party dependencies.** Discuss any proposed exception in an issue first.

### Adding a cleanup rule

Rules live in [`JunkRule+Catalog.swift`](Packages/HavusCore/Sources/HavusCore/Junk/JunkRule+Catalog.swift). Checklist:

- [ ] The data is **regenerable** by the app or tool that owns it (caches, logs, build products). Never documents, databases or user settings.
- [ ] The PR description includes **evidence**, such as official docs or an official command like `brew cleanup` or `go clean -cache`.
- [ ] Pick a `safety`: `.safe` allows an eligible item to start selected, `.review` requires explicit selection. Neither permits unattended removal. Don't put user documents, installers or duplicates in the junk catalog.
- [ ] Add the UI title and description in [`JunkRule+Copy.swift`](Havus/Features/Junk/JunkRule+Copy.swift), and their English in [`Localizable.xcstrings`](Havus/Localizable.xcstrings). The compiler reminds you of the first, CI of the second.
- [ ] Run `make test`. `catalogIsCompleteAndConservative` checks the home-folder boundary and enforces that only the Trash rule may delete permanently. Add fixtures for exclusions and ambiguous or unreadable data.

## Code style

- Identifiers, code comments, commit messages and docs are in **English**. UI text is written in **Indonesian** in the code, with an English translation in the string catalog (see below).
- Format with the `swift-format` that ships with Xcode: `make format` before committing, `make lint` to check.
- Swift 6 strict concurrency: UI and models are `@MainActor`; heavy work (disk scans) runs in background tasks.
- New logic goes into `HavusCore`, with tests. Tests use a temporary home folder and never touch the real one.
- Log what Havus decides and why with `Log`, at `notice` level or above, with paths and names as `.private(mask: .hash)`. See [Logging](docs/architecture.md#logging).

## UI copy (Indonesian and English)

Havus shows Indonesian or English, whichever comes first in the Mac's preferred languages. Indonesian is the source language: the strings in the code are Indonesian, and the English lives in [`Havus/Localizable.xcstrings`](Havus/Localizable.xcstrings).

### Indonesian

The app speaks casual, friendly Indonesian. Keep it consistent:

- Address the user as **"kamu"**, never "Anda".
- Casual but clear: "nggak", "udah", "lagi" and "biar" are fine; avoid heavy slang and abbreviations.
- Buttons name the action: *Pindai*, *Tinjau pilihan…*, *Pindahin ke Tong Sampah*, *Hapus permanen*, *Batal*. Never use only a byte count to describe an irreversible action.
- Name macOS settings the way an Indonesian Mac shows them, such as *Privasi & Keamanan → Akses Disk Penuh* or *Umum → Item Masuk & Ekstensi*.
- Dialogs that delete permanently are **never** playful: state the risk plainly.
- Write UI strings as Indonesian literals in SwiftUI; Xcode adds them to `Localizable.xcstrings`.

### English

Every UI string also needs its English, with the same friendly tone in plain words.

- Add it in Xcode's String Catalog editor (`Localizable.xcstrings`). Xcode adds new strings to the catalog when you build in Xcode; from the command line, `make strings` does it.
- Talk to the user as "you"; contractions are fine. Buttons and menu items use title case (*Scan Now*, *Move to Trash*), everything else sentence case.
- A string with a count needs plural forms, such as *1 file* and *3 files*: choose **Vary by Plural** in the catalog editor. When that string has other arguments too, number them in the English, such as `Moved %1$@%#@leftovers@ to the Trash (%3$@).` Unnumbered ones next to a plural show the wrong values or crash the app.
- CI fails when a string has no English, or when the catalog keeps a string the code no longer uses.

### Glossary

Not fluent in Indonesian? Put the English text in your PR description and a maintainer will help with the Indonesian. Use these terms in both languages:

| English | Indonesian |
|---|---|
| Overview | Ringkasan |
| System Junk | Sampah Sistem |
| Developer Junk | Sampah Developer |
| Scan Separately | Pindai terpisah |
| Browser Privacy | Privasi Browser |
| Old Installers | Sisa Installer |
| Project Cleanup | Sisa Proyek |
| Storage | Penyimpanan |
| Disk Map | Peta Disk |
| Size / Changes / Insights | Ukuran / Perubahan / Rincian |
| Large & Old Files | File Gede & Lama |
| Duplicate Files | File Kembar |
| Manage | Kelola |
| Uninstaller | Hapus Aplikasi |
| Startup Items | Jalan Otomatis |
| Cleanup History | Riwayat Pembersihan |
| Go | Navigasi |
| Resume Review | Lanjutkan tinjauan |
| Review Selection… | Tinjau pilihan… |
| Select Again | Pilih lagi |
| Settings | Pengaturan |
| Check for Updates | Cek Versi Baru |
| Scan | Pindai |
| Clean Up | Bersihin |
| Trash | Tong Sampah |
| Move to Trash | Pindahin ke Tong Sampah |
| Review Entire Trash… | Tinjau seluruh Tong Sampah… |
| Permanently Delete | Hapus permanen |
| Cancel | Batal |
| Open Settings | Buka Pengaturan |
| Full Disk Access | Akses Disk Penuh |
| Leftover files | File sisa |
| In use | Lagi dipakai |
| Review first | Cek dulu |
| Permanent | Permanen |
| Exclusions | Pengecualian |
| Add to Exclusions | Masukin ke Pengecualian |
| Excluded | Dikecualiin |
| Can't be read | Nggak kebaca |
| Turn On / Turn Off | Nyalain / Matiin |
| Running | Lagi jalan |
| Unused | Nggak kepakai |

## Writing the changelog

Write the English entry in [`CHANGELOG.md`](CHANGELOG.md) under **Unreleased**. The Indonesian version goes in the [release draft](docs/maintainer.md#releases-signed-not-notarized-yet). Both are for someone who uses Havus, not someone who read the PR.

Imagine a friend just updated and asked what changed. Tell them what they can do, what they'll see, or which annoyance is gone. Name the button or page if it helps them find it.

- Stick to one idea per bullet. Use a second sentence if it helps. Split unrelated fixes even if they shipped in the same PR.
- Use everyday words. “You” and “you'll” are fine in English. In Indonesian, use “kamu” and the words you'd say out loud. Adding “nggak” to a formal sentence won't make it sound natural.
- Keep the details that affect a decision. Say what's off by default, what stays on the Mac, or what can't be undone. Don't call both moving files to the Trash and deleting them permanently “cleaning up”.

For example, “Cancelling a rescan restores your review” leaves you guessing what comes back. “If you cancel a rescan, the files you picked stay selected” tells you exactly what to expect.

In Indonesian, “Hasil pindai tetap terlihat setelah kamu bersih-bersih” describes the screen. Explain why it matters: “Habis bersih-bersih, kamu bisa langsung cek sisanya. Nggak perlu pindai lagi.”

Read the whole section aloud. If every bullet starts with “Havus now…” or “Sekarang kamu bisa…”, drop the repeated lead-in. If a line just says something is faster or easier, say which wait or extra step went away.

## Checks before a PR

Run these from the repository root, in order. Avoid concurrent Xcode builds against the same build database.

```sh
make lint test test-app build
./scripts/check-strings.sh
./scripts/release-notes.sh > /dev/null
git diff --check
```

The string check reads the Debug build and syncs a temporary copy. `make strings` instead updates the catalog in place. The release-notes command checks the newest **versioned** section, not the Unreleased draft. Neither command publishes anything. For UI changes test Indonesian and English at the minimum window size and check keyboard and VoiceOver behavior. Report manual checks separately from automated tests.

## Commits and pull requests

- One working branch and one PR per focused change. Keep related follow-ups on that branch. PRs are squash-merged. See the [maintainer workflow](docs/maintainer.md#day-to-day-workflow).
- `main` is protected: changes land through pull requests, and CI (`Scan secret` and `Build & test`) must pass.
- Fill in the PR template, and delete the checklist items that don't apply.
- If users will notice the change, [write a changelog entry](#writing-the-changelog).

### Commit messages

Commit messages are in English and use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `chore:`, ...).

- The subject says what changes, in the imperative, in 60 characters or fewer. The reason goes in the body.
- Small changes need no body. Otherwise, write a few lines of prose about why the change is needed and anything the diff doesn't show, wrapped at 72 characters. Leave out the list of changed files: the diff already has it.

```text
fix: add the signing keychain to the search list

The v0.3.0 release run stopped at "no identity found". On the macOS 26
runner, codesign only finds an identity in a keychain on the search
list, even with --keychain.
```

## Never commit sensitive data

The `pre-commit` hook (enabled by `make setup`) blocks certificates (`.p12`, `.cer`), private keys (`.p8`, `.pem`, `.key`), provisioning profiles, `.env` files and `Config/Local.xcconfig`, and scans staged changes when gitleaks is installed. CI scans the full Git history, and GitHub push protection is on.

If you accidentally push a secret, **treat it as leaked**: revoke or rotate it first, then clean up the history.

Also watch for personal data in issues and PRs, such as screenshots or logs that show `/Users/your-name` or private file names.

## Licensing

By contributing, you agree that your contributions are released under the [GNU General Public License, version 3 only](LICENSE) (GPL-3.0-only).

**Don't copy code from projects under a copyleft or source-available license**, such as the GPL (like Mole) or "Commons Clause" (like Pearcleaner). Taking inspiration is fine; write your own implementation.

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). In short: be respectful, and discuss ideas, not people.
