# Architecture

This describes the [0.8.0 source archive](https://github.com/Nyetokid/Havus/tree/v0.8.0). For newer versions, see the [release notes](https://github.com/Nyetokid/Havus/releases). See the [platform contract](stack-decision.md#platform-contract) for OS and CPU requirements.

## Overview

- `Havus/` owns SwiftUI views, AppKit integration, UI copy, preferences and `@MainActor` models. `HavusApp` supplies the window's environments. `RootView` keeps the page models alive across navigation.
- `Packages/HavusCore/Sources/HavusCore/` owns the scanners, path and identity checks, file operations, storage calculations, system integrations and update protocol. It has no UI or third-party packages.
- `Packages/HavusCore/Tests/HavusCoreTests/` tests core behavior. `HavusTests/` covers state, integration, navigation, regression and view sizing in a Debug test host. Neither suite replaces [interactive validation](ux-audit.md#validation-plan).

## Navigation

[`ToolSection` and `SidebarItem`](../Havus/Navigation/SidebarItem.swift) define the order, labels and symbols shared by the sidebar, Overview and Go menu. Do not derive visual order from `SidebarItem.allCases`. [`RootView`](../Havus/Navigation/RootView.swift) maps each identifier to a page. `SidebarItem` raw values also appear in saved history; plan a migration before renaming one.

| Group | Page | State | Core logic |
|---|---|---|---|
| Outside groups | Ringkasan | `OverviewTools` and the shared page models | `DiskSpace` |
| Bersihin | Sampah Sistem | `JunkCleanerModel(.system)` | `JunkScanner` |
| Bersihin | Sampah Developer | `JunkCleanerModel(.developer)` | `JunkScanner` |
| Pindai terpisah | Privasi Browser | `BrowserPrivacyModel` | `BrowserCacheScanner` |
| Pindai terpisah | Sisa Installer | `InstallerModel` | `InstallerScanner` |
| Pindai terpisah | Sisa Proyek | `ProjectCleanerModel` | `ProjectScanner` |
| Penyimpanan | Peta Disk | `DiskUsageModel` | `DiskUsageScanner`, `DiskUsageSnapshot`, `DiskUsageComparison`, `StorageInsights` |
| Penyimpanan | File Gede & Lama | `LargeFilesModel` | `LargeFileFinder`, `LargeFileResults` |
| Penyimpanan | File Kembar | `DuplicateFilesModel` | `DuplicateScanner` |
| Kelola | Hapus Aplikasi | `UninstallerModel` | `AppCatalog`, `LeftoverFinder` |
| Kelola | Jalan Otomatis | `StartupItemsModel` | `LaunchAgentCatalog`, `Launchd` |
| Kelola | Riwayat Pembersihan | `CleanupHistory` | Local summaries, not a scanner |
| Sidebar footer | Tentang Havus | `UpdateCenter` | `UpdateCheck`, `Website` |

`Navigator` keeps up to 50 previous page identifiers in memory. Back and Forward never copy file selections. A new destination after Back clears the forward trail. Go commands use the focused main scene, ignore modal windows and attached sheets, and provide ⌘[, ⌘] and ⌘1. Returning to a page can still trigger its normal refresh, for example for installed apps or launch agents.

`OverviewTools.toggleJunkScan()` starts or cancels only System Junk and Developer Junk. Resume Review lists explicit selections in Browser Privacy, Old Installers, Project Cleanup, Large & Old Files and Duplicate Files. It excludes automatically selected junk. Overview reads **live startup volume** capacity when opened and after successful cleanups. It does not add together overlapping tool totals. An unloaded Disk Map has a neutral Open Disk Map action.

## Removal flow

1. A scanner finds candidates within its scope. A `JunkItem` can group several top-level `removalTargets`; the other tools use their own files, folders, or app components. Selection alone never removes anything.
2. The user confirms a specific action. Moving ordinary items to the Trash and deleting reviewed Trash contents permanently are **separate** decisions. `JunkCleanerModel.clean()` only moves items. `deleteSelectedTrash()` only acts on reviewed Trash contents. The post-cleanup **Review Entire Trash** shortcut scans the eligible contents of `~/.Trash` afresh **before** confirmation, including older items, and refuses an incomplete review. Confirmation does not enumerate new targets. `ReviewIdentity` checks the top-level targets, not every nested byte.
3. [`FileRemover`](../Packages/HavusCore/Sources/HavusCore/FileSystem/FileRemover.swift) is the only removal path. [`PathGuard`](../Packages/HavusCore/Sources/HavusCore/FileSystem/PathGuard.swift) rejects non-file URLs, protected locations themselves, protected system and cloud areas, excluded paths and their ancestors or descendants, and targets not strictly inside an allowed root. It canonicalizes parents but judges the final link itself. Individual scanners can be stricter and refuse links entirely.
4. After validation, `trashItem` is the default. `removeItem` is reserved for reviewed Trash contents. A failed move never falls back to permanent deletion. Reports separate successes from failures. Completed operations update UI, review state and optional [history](#cleanup-history).

### Synchronization and recovery

`OverviewTools.connectReviews()` wires the window's models through weak `ReviewLink` endpoints. Only successful paths are published. Peers drop affected results or revoke affected choices, for example when a duplicate group loses its retained copy. Changes received while a scan is running are applied again before showing its results. Cancel discards the pending queue. No path log is persisted. Files changed outside Havus are not continuously monitored.

`ReviewedMove` distinguishes invalidated reviews, unavailable images, permission failures and other failed moves. `SkippedItems` displays session-only details. **Select Again** only selects a retryable item, never moves it. Changed or uncertain targets need another scan. Project and duplicate scans report phases and counts. Completion counters also flag a saved Disk Map as out of date.

## Cleanup rules

[`JunkRule.catalog`](../Packages/HavusCore/Sources/HavusCore/Junk/JunkRule+Catalog.swift) covers **only** the two junk pages. See [Adding a cleanup rule](../CONTRIBUTING.md#adding-a-cleanup-rule) for the evidence required.

| Property | Meaning |
|---|---|
| `relativePath` | A location inside the home folder |
| `strategy` | `.eachChild` offers children individually. `.wholeContents` groups eligible contents and keeps the parent. |
| `safety` | Eligible `.safe` items start selected except in-use items and incomplete whole-content groups. `.review` requires explicit selection. Both require confirmation. |
| `removal` | `.moveToTrash` by default. Only `.trash` uses `.deletePermanently`. |
| `excludedNames` | Direct children never offered by this rule, such as protected sync state |

The general rule skips direct children claimed by more specific rules, such as Homebrew inside `Library/Caches`. Browser cache parents are reserved for Browser Privacy. Unreadable targets are skipped and incomplete scans are labeled. Counts refer to top-level targets, not checkboxes or recursive file counts. A Trash containing only empty folders or zero-byte files can still have targets.

## Cleanup history

Recording is off by default. `RootView` shares a `CleanupHistory` across all removal tools. Each cleanup asks for a recorder before starting. Turning recording off or clearing history invalidates pending recorders. Enabling it again never records earlier work. Scans and empty operations create no entries.

`CleanupHistory.entries.v1` in local preferences holds up to 50 summaries, newest first. Each has an entry UUID, date, source and counts, sizes and failure information. No filenames, paths, browser profiles or raw errors are recorded. Bytes processed are not a change in free disk space. Clearing history does not empty the Trash; disabling it keeps prior entries. This is not an undo log. [Disk Map](#disk-map) has independent storage and may contain names.

## Browser privacy

`BrowserCacheScanner` checks HTTP caches and selected local profile stores independently. Supported browsers are Safari, Chrome, Firefox, Edge, Brave and Arc. For [Chromium browsers](https://chromium.googlesource.com/chromium/src.git/+/HEAD/docs/user_data_dir.md#user-cache-directory) it offers `Cache` under `Default` and numbered profiles, not the entire profile. Firefox uses [HTTP cache v2](https://firefox-source-docs.mozilla.org/networking/cache2/doc.html) (`cache2`). Safari's sandboxed `WebKitCache` requires Full Disk Access. Missing locations do not trigger a fallback search through Application Support.

Cache cleanup shipped in 0.7.0. For [#20](https://github.com/Nyetokid/Havus/issues/20), `BrowserProfileData` adds a separate, metadata-only check of known Application Support profiles. Nothing starts checked. Each choice is **one whole local file or folder**, across all sites and dates in that store. Nothing reads or edits database records. This is not a secure erase: files remain in the Trash, and sync can bring data back. Use the browser for narrower choices, synced data and stores that aren't offered.

- **Chrome, Edge, Brave and Arc:** require a `Preferences` file under `Default` or a numbered profile. [History includes the downloads list](https://chromium.googlesource.com/chromium/src/+/main/components/history/core/browser/history_database.cc), not downloaded files. Skip ambiguous cookie migrations. Offer [IndexedDB](https://chromium.googlesource.com/chromium/src/+/main/content/browser/indexed_db/file_path_util.cc) only when the entire directory contains recognized HTTP(S) origin stores and blobs. Skip mixed extension storage and unknown layouts. This does not clear every kind of site storage.
- **Firefox:** require `prefs.js` for profile data. Offer cookies separately from [`formhistory.sqlite`](https://github.com/mozilla-firefox/firefox/blob/main/toolkit/components/satchel/FormHistory.sys.mjs), which supplies form completions and [local search suggestions](https://github.com/mozilla-firefox/firefox/blob/main/toolkit/components/search/SearchSuggestionController.sys.mjs). These share one file, so they are one choice. Leave [Places](https://firefox-source-docs.mozilla.org/browser/places/index.html) (browsing history and bookmarks) and shared site storage to Firefox.
- **Safari:** Full Disk Access gates both the original `WebKitCache` and [identified WebKit stores](https://webkit.org/blog/14423/building-profiles-with-new-webkit-api/). Inside Safari’s container, inspect only `Library/WebKit/WebsiteDataStore/<UUID>/NetworkCache` ([Cocoa paths](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/WebsiteData/Cocoa/WebsiteDataStoreCocoa.mm)). Show the store ID, not a guessed [profile name](https://support.apple.com/en-us/105100). Never offer a store root or its other contents. Require [versioned cache directories](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/NetworkProcess/cache/NetworkCacheStorage.cpp) with a salt and only the known Records and Blobs folders. [WebKit links records to blobs](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/NetworkProcess/cache/NetworkCacheBlobStorage.cpp); count those files once and reject links outside the cache. Recheck the tree before moving it. Leave [synced history](https://support.apple.com/guide/safari/clear-your-browsing-history-sfri47acf5d6/mac) and [website data](https://support.apple.com/guide/safari/manage-cookies-sfri11471/mac) to Safari.
- **Review:** block running browsers and exclude their bytes from availability. Quit App requests normal termination. Check again before every move. Reject links along the path and verify the cache directory's volume and inode. For profile data also compare identity, size and change time, plus a session-only tree fingerprint for IndexedDB. Reject hard-linked database files and skip changed stores until the next scan.
- **SQLite:** never move a [database with recovery data](https://www.sqlite.org/howtocorrupt.html). Block `-shm`, mixed journals and nonempty companions. An empty regular `-journal` from truncate mode stays in place. Firefox 153.0.1 also left a zero-byte `cookies.sqlite-wal` after a normal quit. A [truncate checkpoint](https://www.sqlite.org/c3ref/wal_checkpoint_v2.html) can leave a WAL with no frames. Only for Firefox cookies, allow a lone, regular, single-link zero-byte WAL on the same volume. Recheck its presence, identity and size before moving just the database. Never open, truncate or remove the WAL.

## Old installers

Only an explicit scan lists regular DMG, PKG, MPKG and XIP files directly under `~/Downloads`. No subfolders, redirected Downloads, hidden files, links, aliases, cloud placeholders or empty files. An extension is not evidence the file is disposable. Havus never mounts, launches or unpacks a candidate to classify it.

- **Age:** newest of creation, modification and, when available, directory addition dates at scan time. Choose any age or at least 7, 30 (default) or 90 days. Hiding a row clears its selection. Completed scans start unchecked; cancelling a rescan restores the prior review.
- **Disk images:** `/usr/bin/hdiutil info -plist` supplies the attachment list when needed. No candidate name is sent to the command. Both Old Installers and Large & Old Files block attached and unknown DMGs, and check again before the move.
- **Removal:** recheck identity, metadata and exclusions. Downloads is the only allowed root here. Changed or unverified rows require a new scan.

## Project cleanup

The user picks a directory strictly under home. Project discovery stops after four levels, skips hidden directories, generated trees and packages, and stays on the home volume outside Library and Applications. Measuring a candidate and checking source activity can look deeper than discovery. The chosen root is not saved as a project preference. Scans and validation run off the main actor without requesting cloud materialization.

| Candidate | Evidence required | Rebuild cost |
|---|---|---|
| `node_modules` | `package.json`, `package-lock.json`, `node_modules/.package-lock.json`; reject regular files newer than the hidden lockfile | [npm ci](https://docs.npmjs.com/cli/v12/commands/npm-ci) replaces this directory; reinstalling can require downloads and running install scripts. |
| `.next/cache` | `package.json` and `.next/build-manifest.json` | [Next.js build cache](https://nextjs.org/docs/app/guides/ci-build-caching) is regenerated on build. Keep the rest of `.next`. |
| `.build/out` | `Package.swift` and `.build/workspace-state.json` | SwiftPM rebuilds its output (`swift package clean --help` describes the artifacts). Leave dependency checkouts, repositories and other layouts alone. |
| `target` | `Cargo.toml`, `target/.rustc_info.json` and `target/CACHEDIR.TAG` | [Cargo clean](https://doc.rust-lang.org/cargo/commands/cargo-clean.html) removes this output by default; the next build must recreate it. |

Havus never runs a project's build tools, manifest or install scripts. It checks ancestor Git indexes with system Git's `ls-files` (no optional locks, hooks or file-system monitor). Tracked targets, unsupported Git links, nested repositories, excluded targets and unreadable trees are not offered for removal. Links inside generated folders are not followed. Activity uses visible source file, manifest and artifact modification dates, not a running-process detector. Activity in the last seven days blocks selection. A second pass rechecks the project and a process-local fingerprint of the reviewed tree's metadata. These checks cannot prove every untracked file is disposable. Never preselect artifacts.

## Large and old files

`LargeFileFinder` queries Spotlight and falls back to Desktop, Documents, Downloads, Movies, Music and Pictures when Spotlight returns no candidates. It filters by allocated size and optionally by last use, falling back to modification date. Hidden paths, `~/Library` and files inside packages are outside its scope. `LargeFileResults` indexes ordered results by URL. The highlighted row and Quick Look are separate from removal selections. Return toggles a choice; ⌘Return opens review.

The old list is disabled while a new search runs. Cancelling restores the last applied filters. Only unchanged visible files keep their selection after a completed search. At removal, recheck the reviewed identity, location, exclusions and [DMG status](#old-installers). Keep Finder accessible for blocked rows.

## Duplicate files

- **Scope:** one or more chosen folders inside home. Stay on the home volume. Skip hidden items, Library, Applications, media libraries, packages, Git repositories, `node_modules`, installer images and incomplete downloads. Reject aliases, links, hard-linked files, empty files and cloud placeholders. Multiple scan roots cannot count a device/inode pair twice.
- **Matching:** group by logical size. For possible matches, compare SHA-256 of the first 64 KiB, then of the whole file, in chunks of at most 1 MiB. The prefix already covers small files. Read with `O_NOFOLLOW_ANY`, verify identity and timestamps and skip nonempty resource forks. Compare file data, not Finder tags. APFS copies can share blocks; sizes do not promise reclaimed space.
- **Review:** nothing starts checked. At least one copy must remain. Show differing path segments, with full paths and Finder actions for both items. Before each move, check paths, exclusions and identities again, compare bytes directly and verify the full digest. A changed or missing keeper stops the move. Exclusion changes clear the review. The scanner does not persist paths or hashes.

## Uninstaller

`AppCatalog` scans `/Applications` and `~/Applications`, including one level of vendor folders. `LeftoverFinder` looks for related data in the user's Library. Exact bundle matches can start selected; looser matches require review. The running-app check is repeated before removal. If the app was selected but could not be moved, Havus stops before moving its data. Reset App is a separate choice that keeps the app installed. Partial uninstall results show failed paths in the session, not in saved history.

## Exclusion list

- **Storage:** `ExclusionStore` keeps the user's chosen paths in `UserDefaults` under `Exclusions.paths`. `RootView` propagates changes to the models. Removing protection does not silently reselect anything.
- **Scope:** `ExclusionList.blocks(_:)` covers protected paths, descendants and containing folders. Literal and resolved forms are compared without regard to case or Unicode normalization. Some scanners inspect metadata before filtering; exclusions prevent removal, not all reads. A grouped junk item can disappear as a whole when one target becomes protected.
- **Exceptions to hiding:** Disk Map still measures and labels excluded items; its local file can contain their names and sizes. Uninstaller can show a protected app so its bundle still helps identify shared data. The app itself cannot be selected; its own unprotected leftovers can be reviewed separately.
- **Pending moves:** Browser Privacy, Old Installers, Project Cleanup and Large & Old Files cancel an affected item's pending validation. A protected descendant can also block a parent. A queued item must still be selected at its turn, even if an exclusion is later removed. Uninstaller checks each queued app and leftover after path validation. An exclusion or an overlapping removal in another tool revokes that target for the rest of the batch. Blocking the app stops the uninstall before its data moves. Duplicate Files cancels its batch when exclusions change. `FileRemover` checks cancellation again after path validation. Cancellation cannot undo an operation that already started.

## Startup items

`LaunchAgentCatalog` lists agents directly in `~/Library/LaunchAgents`. If Havus cannot parse a job, the UI marks its settings as unreadable, not unused. A program counts as missing only when its path is known to be absent, not merely inaccessible. The UI suggests turning an item off first, not assuming a missing executable makes its file disposable.

- Ownership checks use `AssociatedBundleIdentifiers`, the enclosing app and bundle ID prefixes. Only stronger matches qualify for automatic leftover selection in Uninstaller. Startup Items can open a known owner in Uninstaller.
- `Launchd` reads `launchctl list` and `launchctl print-disabled gui/<uid>`. Overrides take precedence over the plist's `Disabled` key. `SMAppService.statusForLegacyPlist(at:)` also checks the user's Login Items setting. A switch owned by System Settings stays there.
- Turning off uses `disable` and `bootout`; turning on uses `enable` and `bootstrap`. The plist stays in place. Removal uses `FileRemover` with the user's LaunchAgents folder as its root, then stops the job once its file is in the Trash.
- This is not a system-wide login item manager. Other login items are linked to System Settings. System agents and daemons are [future work](#root-helper-plan-next-phase), not part of the app today.

## Disk map

The three views share `DiskUsageModel` and are read-only with respect to user files. Havus does not scan home on launch. The page tries to load the last map when opened. A home scan requires a user action.

- **Size:** `DiskUsageScanner` counts allocated bytes, including hidden items, without following symlinks. Packages are shown as a unit. The root and folders with retained detail list up to 50 largest entries by default; the rest are aggregated. Non-root folders under 10 MB retain no list. Opening one explicitly scans that folder. The scanner disables cloud materialization on its thread. Incomplete measurements are labeled. VoiceOver labels describe names, sizes, exclusions and shares.
- **Persistence:** `DiskUsageSnapshot` writes `~/Library/Application Support/<bundle ID>/DiskMap.plist` atomically. This includes retained names, sizes, scan start date, Full Disk Access status and, when available, home volume name and capacity readings from the scan. Debug uses its own ID. Saving is serialized. Navigation positions stay in memory. After rescan the breadcrumb stops at the deepest available folder. `DiskMap.lastRemoval` helps signal stale results.
- **Changes:** `DiskUsageComparison` compares two consecutive completed home scans. Opening a small folder or cancelling a rescan never advances the baseline. Different Full Disk Access settings prevent a comparison. Net changes use complete folder totals, not sums of displayed rows. Readable siblings remain comparable under an incomplete parent. Absence is meaningful only if the opposite listing is complete and untruncated. Missing historical detail is never reconstructed by rescanning.
- **Optional retention:** the previous map stays in memory by default. `DiskMap.keepsPrevious` opts into saving one compatible earlier map alongside the latest one. Switching it off rewrites the file with the latest map only. This is independent of Cleanup History.
- **Insights:** `StorageInsights` groups measured home bytes by known relative paths. Count each child once; unlisted bytes stay with their parent category or Other. Percentages use the mapped home total. Exploring a retained folder needs no new scan. The estimated unmapped amount is volume usage minus mapped bytes, not recoverable space. Shared APFS blocks, purgeable space and mounted volumes can make these figures differ. Suppress the estimate if the map exceeds reported usage or the volume reading is invalid or missing. Old maps do not borrow a live reading.

## Concurrency

Core scanner functions are synchronous and `Sendable`. App models publish state on the main actor. Use `Background.run` for cancellable blocking work; it forwards cancellation to its detached task. Junk scans use a task group per page. Per-item checks that must react to exclusions keep a cancellable task handle. Check cancellation in long loops and before publishing results. Cancelling a scan must not discard the previous review. A rescan and a removal must not race on the same page.

## macOS permissions

Full Disk Access is optional. Havus probes protected files without requesting a prompt and rechecks when the app becomes active. macOS may still request folder-specific permissions. Without full access, Disk Map and Large & Old Files skip protected media locations through `MediaLibraries`; Safari cache scanning also needs that permission. Full access does not guarantee every path is readable or override exclusions.

macOS can require App Management to uninstall an app. User launch agents operate inside the user's GUI domain, without a privileged helper. Official builds since 0.3.0 have used a consistent signing identity. Debug has its own bundle identifier (`id.nyetok.havus.debug`) and permission state. See [signing](maintainer.md#release-signing-certificate).

## Update check

Havus uses `URLSession` to ask `havus.web.id` for a version number. It does not query GitHub directly, download an update, install software or determine hardware compatibility. User-initiated links and reports open in external apps.

- **Consent:** the welcome step offers **Cek manual aja** (Check Manually) and **Nyalain cek otomatis** (Turn On Automatic Checks). The automatic setting defaults to on when unset, but automatic requests wait for the disclosure to be acknowledged. A separate notice for existing users offers **Oke** and **Matiin**. An earlier opt-out remains off. The switch is available in the app menu and Settings → General.
- **Counted requests:** on launch or activation, a due automatic check can make `GET /v1/check` with `v` (app version), `os` (macOS major/minor), `d` (UTC day) and applicable first-check flags `new`, `w` (ISO week) and `m` (month). Flags derive from the last counted day. No device ID, CPU architecture or file data is included. The website handles aggregation and country lookup separately from this repository.
- **Manual checks:** a manual check may use the day's first counted request if automatic checks are enabled and the disclosure was acknowledged. Otherwise it uses `GET /v1/latest` with no version or device parameters. A successful counted response marks the UTC day even if no version was returned. Failed automatic requests wait at least 15 minutes before retrying on a later activation. There is no always-running polling daemon.
- **Response:** the session is ephemeral, with no cookies or cache and fixed `User-Agent` and `Accept-Language` headers. The app reads only the `latest` version string and builds the localized changelog URL itself. Existing installations may announce a build they cannot run. See the [website and release checklist](maintainer.md#releases-signed-not-notarized-yet).
- **Debug:** without `HAVUS_CHECK_SERVER`, no automatic requests run. About, Settings and the sidebar label the build as a development build. A manual check is uncounted and shows the published version without comparing it to the placeholder, even when a previous result is cached. Developers can opt into the normal comparison and counting behavior against a local test collector, e.g. `HAVUS_CHECK_SERVER=http://127.0.0.1:8790`. Debug settings are separate. Tests do not need the public endpoint.

## Logging

`Log` uses the unified logging subsystem `id.nyetok.havus`. Categories are `app`, `scan`, `removal`, `launchd`, `updates` and `reports`. Use `notice` or above for decisions. Keep user paths and names private (`.private(mask: .hash)`); prefer public counts, sizes, durations, rule IDs and error codes. Availability and retention depend on macOS.

```sh
/usr/bin/log show --last 1h --info --predicate 'subsystem == "id.nyetok.havus"'
```

`LogExport` tries the system log store, falling back to the current process when unavailable. Earlier sessions may therefore be absent. Logging and user-facing Cleanup History are separate.

## Crash reports

Crash reports are not uploaded automatically. `CrashReport` looks in `~/Library/Logs/DiagnosticReports` and `Retired` for a `bug_type` 309 report matching the process and bundle ID. `ProblemReportCenter` establishes a baseline on first launch. Subsequent launches can offer a new crash once, unless onboarding or the update notice takes priority.

**Help → Report a Problem…** opens a GitHub issue or email with version information. When available, Havus shows temporary copies in Finder for the user to inspect and attach. A crash copy replaces the home path with `~`; review it for other personal details. A crash prompt requests log lines from the preceding three hours through one minute after the crash. A manual report requests up to a day of logs and a crash from the past week if available. GitHub issues are public; use [private reporting](../SECURITY.md) for security issues. See [symbolication](maintainer.md#reading-a-crash-report).

## Languages

Indonesian is the source language. SwiftUI literals are keys in [`Havus/Localizable.xcstrings`](../Havus/Localizable.xcstrings), with English translations and plural variations. macOS picks the language, falling back to Indonesian. `Format` uses the app locale and region for dates and sizes. Build before running `./scripts/check-strings.sh` to check a synced copy against compiler output. `make strings` updates the catalog itself.

## Adding a feature

1. Implement scanning and validation in `Packages/HavusCore/Sources/HavusCore/` with temporary fixtures. Keep UI state and localized copy in `Havus/Features/`. See [Contributing](../CONTRIBUTING.md).
2. Add the page to `SidebarItem`, one `ToolSection`, `RootView.detail`, `OverviewTools` and Overview's activity/status UI. Keep the minimum window size usable; avoid fixed vertical sizing of wrapping text outside scroll views. Check keyboard focus, VoiceOver and Reduce Motion.
3. For cleanup, wire exclusions, reviewed scope, `FileRemover`, change propagation, history and completion counters. Test changed targets, partial failures, cancellation and retry. Use `HavusTests/` to exercise interactions between tools.
4. Update the catalog, glossary, architecture, README and [Unreleased](../CHANGELOG.md#unreleased) where relevant. Don't rewrite published release notes to describe new behavior.

<a id="root-helper-plan-next-phase"></a>

## Proposed root helper

This is a proposal, **not an implemented feature or a scheduled release**. [Notarization and Developer ID](https://github.com/Nyetokid/Havus/issues/23) precede [privileged maintenance](https://github.com/Nyetokid/Havus/issues/19), which also affects system-wide [startup items](https://github.com/Nyetokid/Havus/issues/18). The design calls for a user-approved `SMAppService` daemon, an XPC connection restricted to the signed app, an allowlist of operations and independent root-side path validation. The current app does not run this helper.
