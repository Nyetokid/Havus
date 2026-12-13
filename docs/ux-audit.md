# Havus UX audit · 13 December 2026 (historical)

> **Not an open backlog.** [PR #88](https://github.com/Nyetokid/Havus/pull/88) merged the implementation follow-up for UX-01 through UX-16 into `main` ([`30d965f`](https://github.com/Nyetokid/Havus/commit/30d965f95199de844a91be58dc5a39656fc3fe42)). These changes postdate 0.7.0. For live status run `make status` and check [Unreleased](../CHANGELOG.md#unreleased). Use the [validation plan](#validation-plan) for remaining manual checks.

**Original scope:** a development build based on `e22a9b5` with the exclusion and integration changes under test. It was not an audit of the published 0.7.0 binary. No user study, release or production cleanup was performed.

**Original priority:** UX-01 through UX-05 focused on understanding which files will move, which will be deleted permanently and what actually succeeded.

## Implementation follow-up

The table describes the merged response. The findings below preserve the original observations in the present tense for reproduction on the old build. They are not claims about the current UI. The follow-up included 12 offscreen scenarios in each language. Automated tests and renders do not constitute participant sign-off.

| Findings | Implemented response | Evidence / remaining check |
|---|---|---|
| 01, 12 | Independent move-only and delete-only actions, separate counts and sizes, explicit scope of the entire Trash. | Mixed and replacement tests in `UXAuditTests`; localized sheet renders. Check Escape and VoiceOver on device. |
| 02 | Differing path segments, full-path disclosures, Finder buttons for both paths and a readable keeper. | Long-path test and review renders; verify Finder focus manually. |
| 03, 04 | In-memory removal propagation, scan replay, parent invalidation, identity checks and shared DMG policy. | Both directions and replacement tests; attachment state simulated, not a real mount. |
| 05 | Stop on blocked app, distinguish intentional reset, show partial failures with Finder links. | Injected denied move, explicit reset test and partial result render. |
| 06, 08, 09, 14 | Correct scope and storage copy, neutral cold map state, optional access, recovery guidance and three history states. | Code and localized layout checks; system dialogs still manual. |
| 07, 10 | Detected and selectable counts, distinct blocked states, scan stages, session-only skip details, explicit retry selection. | `ReviewProgressTests`, retry test and filtered/locked result views. |
| 11, 13 | Independent keyboard-focusable disclosure and selection buttons, reduced animation, compact permission disclosure and quick menus. | Overview and layout renders. Test keyboard focus, contrast and spoken announcements in a foreground window. |
| 15, 16 | Cautious startup-item guidance, review-before-sharing prompts and action-specific wording in both languages. | String catalog and source review. |

## How the evidence was gathered

- **View:** 21 offscreen states in each of Indonesian and English (42 renders) using SwiftUI views on macOS 27.2.1 / Xcode 27.2. The isolated host used temporary files, a demo volume, controlled permission and browser states, synthetic outcomes and shortened fixture paths. Most detail panes were 649 × 500 pt, with a taller dark Overview and separate sheet sizes. The long-path case used the shared review view with the same entry format as Duplicate Files. Window chrome, key-window button styling and Settings tabs are not reliable in this setup.
- **Model:** four read-only or simulated checks in a temporary copy. A fake mounted-image list was supplied, large files used the filesystem fallback, and the one simulated move went to another temporary directory. No real disk image, Trash or installed app was changed. The checks describe states, not proof of data loss.
- **Code:** reviewed navigation, onboarding, every tool, Settings, About, update and support flows. Findings are marked by evidence, not assumed frequency. File references below are relative to `Havus/` except where specified.
- **Still manual:** VoiceOver speech and focus, actual keyboard routing, color contrast in active windows, Quick Look, system permission prompts, real mounts, large libraries, and the minimum supported macOS 26 on Apple silicon. The render pass does not certify accessibility or compatibility.

## Original high-priority findings

### UX-01 · A mixed cleanup hides the irreversible action in its final button [View + Code]

In System Junk select six Trash entries and two ordinary items. Permanent rows correctly appear first and the note reports both counts. But the title is **Clean up 8 items?** and the final button **Clean Up 1.7 MB**. That number combines two different outcomes. The Trash is a grouped choice; the review is not an editor.

**Change:** separate permanent deletion from ordinary cleanup, or make the irreversible count explicit in the title and destructive button. Offer a direct way to keep the Trash untouched. Distinguish bytes moved from bytes deleted. Do not label either as guaranteed free space.

**Accept:** before scrolling, a user can name both actions, keep all six Trash items and continue with only the two moves. Escape cancels without losing selection. Repeat with zero-byte files and VoiceOver. See `Features/Junk/JunkCleanerView.swift` (`TrashReview`, `JunkResultRow`) and `Shared/SelectionReview.swift`.

### UX-02 · Different duplicate paths can look identical at confirmation [View + Code]

Two `Video.mov` paths differed only in a middle directory (`2024` versus `2025`); the keeper was under `2026`. At 510 pt, both selected paths and the keeper details lost the distinguishing component. The tooltip is for the target only. On the list itself, the last remaining copy is correctly protected but its label is dimmed with the entire disabled button.

**Change:** show the shortest unique path components for each copy, keep the retained copy readable, provide expandable full paths and Show in Finder for both sides. Explain how to change the keeper. Keep the existing mandatory-copy check.

**Accept:** all three locations are distinguishable without hover, including with keyboard and VoiceOver. No group can be fully selected. See `Features/Duplicates/DuplicateFilesView.swift` and `Shared/SelectionReview.swift`.

### UX-03 · A file moved by one tool stays selected in another [Model + Code]

Scan a 52 MB pair in Downloads in both Duplicate Files and Large & Old Files. Mark the same copy in both. Simulate moving it with Duplicate Files, then return to Large & Old Files. The source was gone, but the other model still reported one selected file (52,002,816 allocated bytes). `RootView` invalidates Disk Map and refreshes capacity, not the other result lists.

**Change:** communicate successful removals between in-memory models. Drop affected selections and update counts; if the impact is uncertain, label the list stale and require review again. Revalidate identity before acting on old selections. Do not persist a path log.

**Accept:** test both directions, a file replaced at the same path, a removed parent, partial failures, and an unrelated selected file that should remain. See `Navigation/RootView.swift`, `Features/Overview/OverviewTools.swift`, `Features/LargeFiles/LargeFilesModel.swift`.

### UX-04 · The same DMG has different selection rules [Model + Code]

With a simulated attached 51 MB DMG and Any Age, Old Installers kept the selection at zero. Large & Old Files at 50 MB allowed the same image to be selected. No move was attempted. Duplicate Files already skips installer formats.

**Change:** route DMGs to Old Installers or apply the same attachment policy in every tool. Keep Show in Finder available and state why a file is blocked. Recheck immediately before the move.

**Accept:** attached and unknown states cannot be submitted through either tool. After eject and rescan, the file is selectable only by explicit choice. Test a mount that appears after review. See `Packages/HavusCore/Sources/HavusCore/Installers/InstallerScanner.swift` and `Features/LargeFiles/LargeFilesModel.swift`.

### UX-05 · Partial uninstall can read as success [View + Code]

An injected outcome with the app moved, one leftover moved and four skipped shows a checkmark and **All done!** above the failure count. In the reverse case, the implementation attempts selected leftovers even if moving the app failed. Exact bundle matches can include app data and settings. The latter is a code-path observation, not a live uninstall test.

**Change:** distinguish complete, partial and blocked outcomes. If the app itself could not be moved, stop before touching its data unless the user separately chooses a reset. Label reset explicitly and explain which settings or data may be affected.

**Accept:** a blocked app leaves selected data alone, an intentional reset remains possible, and any failed count yields a warning with a next action. See `Features/Uninstaller/UninstallerModel.swift` (`select`, `removeSelection`) and `UninstallerView.swift` (`OutcomeView`).

## Original medium-priority findings · clarity and recovery

| ID | Evidence and impact | Change and acceptance test |
|---|---|---|
| UX-06 | **Model + Code.** Settings says exclusions never appear in scans. An excluded Downloads folder remained visible, labeled excluded, on Disk Map. The map can save names and sizes. | Explain that exclusions prevent cleanup, not read-only space accounting. State what the map stores, independently of Cleanup History. Protect a folder, rescan and reopen: the explanation, badge and results must agree. `Features/Exclusions/SettingsView.swift`, `Features/DiskUsage/DiskUsageModel.swift`. |
| UX-07 | **View + Code.** Project Cleanup can say **0 bytes available** while showing recent artifacts. Old Installers uses a similar zero when all matches are under the age filter. The sheet for unknown DMGs suggests ejecting even if attachment status could not be verified. | Separate no matches, filtered, recent, in use, unknown and unreadable. Show detected versus selectable counts, surface the reason outside disabled controls, and offer the relevant action (change age, choose another folder, check again). Test each state alone and in combination. `Features/Projects/ProjectCleanerView.swift`, `Features/Installers/InstallerView.swift`, `Features/BrowserPrivacy/BrowserPrivacyView.swift`. |
| UX-08 | **Model + Code.** With a valid saved map, a fresh model has `mapDate == nil` until Disk Map opens. Overview calls that **Not scanned yet**. | Show neutral **Open Disk Map** before the saved state is known or read only its timestamp. A cold launch with a saved map must not imply no previous scan or trigger a scan. `Features/Overview/OverviewView.swift`, `Features/DiskUsage/DiskUsageModel.swift`. |
| UX-09 | **View + Code.** Onboarding says Full Disk Access lets Havus check everything. Large Files and Disk Map favor Open Settings over proceeding. Limits such as skipped locations still apply even with access. | Describe specific added coverage and what still works without the permission. Let users defer, then request access at the relevant task. Test decline, re-entry and grant; don't promise complete coverage. `Features/Onboarding/OnboardingView.swift`, `Shared/Components.swift`, `Features/LargeFiles/LargeFilesView.swift`. |
| UX-10 | **Code.** Project and duplicate scans show a generic wait even when verifying many files. Several failure notices give only a count or ask the user to rescan; failed duplicate groups disappear. | Name the phase, show bounded progress or items checked, and keep a session-only explanation of skipped items with a targeted retry. Keep history free of paths. Test cancellation, partial success, and retry without repeating successful moves. `Features/Duplicates/DuplicateFilesModel.swift`, `Features/Projects/ProjectCleanerView.swift`, `Shared/CleanupNotice.swift`. |
| UX-11 | **Code.** The checkbox, row click and Space have different meanings by page. Junk group expansion is a tap gesture and accessibility action, unlike Large Files’ explicit key handling. Some disabled controls also dim the explanation. | Use a focusable disclosure separate from selection. Keep reasons and the keeper readable. Verify keyboard-only selection, disclosure, Quick Look, Escape and focus restoration with VoiceOver. Check Reduce Motion on Uninstaller and Disk Map, not just Large Files. `Shared/Components.swift`, `Features/Junk/JunkCleanerView.swift`, `Features/LargeFiles/LargeFilesView.swift`. |
| UX-12 | **View + Code.** Success notifications suggest emptying Trash to free space. A user arriving from a single cleanup could expect only that operation’s files. The shortcut actually scans all eligible Trash contents. | Label the scope at the shortcut and again above the list. Clarify that the action can include unrelated items already in Trash. Test with an older document and a new cleanup side by side. `Shared/CleanupNotice.swift`, `Features/Junk/JunkCleanerModel.swift`. |

## Original polish and discoverability findings

- **UX-13 · Overview [View].** At 649 × 500 pt with the permission banner, Storage and Manage start below the fold. Keep the clear separation between Scan Junk and the independent tools. Test a smaller permission reminder and direct shortcuts to disk analysis and pending reviews before adding another card. Scrolling by itself is not a defect.
- **UX-14 · History and recovery [View + Code].** Distinguish recording off, recording on with no entries, and existing history with recording now off. Explain that history is not an undo log. Keep Open Trash available and provide a short Finder Put Back hint. Preserve the existing 50-summary cap and no-filenames policy.
- **UX-15 · Startup and support [Code].** A missing executable isn't proof that its startup entry is disposable. Prefer **Program not found. Try turning it off first.** Keep the current off-only alternative. Before sharing logs or crash reports, explicitly remind users to inspect attachments. `Features/StartupItems/StartupItemsView.swift`, `Features/ProblemReports/ProblemReportViews.swift`.
- **UX-16 · Language [View + Code].** Use one vocabulary for select, review, move, permanently delete and refresh. Translate the meaning of technical terms before the term itself, especially APFS and build artifacts. Replace **Cari Aja** with **Cari tanpa akses penuh** where space permits. Test strings at the minimum width with long app and volume names.

## Validation plan

1. **First session:** without Full Disk Access, identify what Scan Junk covers, scan only the intended scope and return to a pending review from the sidebar and Go menu.
2. **Decisions:** have participants name the irreversible count and the retained duplicate path before confirmation. Use only disposable fixture data. Require zero unintended selections, moves or deletions.
3. **Failures:** simulate a denied uninstall, a changed keeper, partial reads, a mounted image and a change of exclusion during validation. Ask what happened, what remains and what they would do next.
4. **Storage:** ask whether unmapped bytes are safe to delete, what exclusions mean on the map and what persists after restarting. Preserve the current distinction between disk usage, file sizes and free space.
5. **Accessibility and hardware:** Indonesian and English; 900 × 560 and 1040 × 700 windows; light and dark; keyboard only, VoiceOver, Reduce Motion and Increase Contrast. Check actual sheets, toolbar overflow, focus return, Finder reveal and Quick Look on macOS 26 Tahoe and the latest supported macOS, both on Apple silicon. Intel and macOS versions before 26 are outside the test matrix for releases after 0.7.0.

Record task completion, incorrect action predictions, recovery without help and time to first correct action. These are proposed acceptance checks, not measured participant outcomes.
