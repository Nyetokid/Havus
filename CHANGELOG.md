# Changelog

All notable changes to Havus are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Havus uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

**Compatibility:** Builds after 0.7.0 require **macOS 26 Tahoe or later on Apple silicon**. If you have an Intel Mac or run macOS 14 or 15, stay on [Havus 0.7.0](https://github.com/Nyetokid/Havus/releases/tag/v0.7.0), the last universal build.

### Added
- In **Browser Privacy**, review additional Safari network caches separately. They’re labeled with WebKit IDs, not profile names. Use the Safari guide to clear history by profile or remove data for specific sites.
- In **Browser Privacy**, quit Chrome, Edge, Brave or Arc to review browsing and download history, cookies and site data (IndexedDB) by profile. Nothing starts selected. Clearing cookies can sign you out, and removing site data can cost you offline drafts.
- In Firefox profiles, you can move form and search history to the Trash separately from cookies. This can remove suggestions as you type. Your browsing history and bookmarks stay in Firefox.
- The **Go** menu opens any tool with the sidebar hidden. Press ⌘[ to go back, ⌘] to go forward or ⌘1 to return to Overview.
- Open **Disk Map → Insights** to see how much space your downloads, apps, developer tools and other folders use. Expand a category to see what’s included. The estimate outside the map isn’t a cleanup target.
- **Duplicate Files** finds identical files across folders, even when the names differ. Preview copies with Quick Look, then expand a pair to see which file stays and which moves to the Trash. Havus checks both files again before each move.
- In **Project Cleanup**, choose a folder to see npm dependencies, Next.js caches and build output from SwiftPM and Cargo grouped by project. Nothing starts selected, and recent work stays off limits.
- Where did the space go? Open **Disk Map → Changes** after a second scan to see which files and folders grew or shrank. Turn on **Keep the previous map on this Mac** to revisit the comparison after quitting.
- Old Installers helps you spot DMG, PKG, MPKG and XIP files in Downloads. Check them in Finder and choose which ones to move to the Trash. Nothing starts selected.
- In Large & Old Files, use the arrow keys to highlight a file, Space to preview it, and Return to select or deselect it. Press ⌘Return to review your choices. Nothing moves to the Trash until you confirm.

### Changed
- In System Junk, moving ordinary items to the Trash and permanently deleting Trash contents are separate decisions. You can leave everything already in the Trash untouched.
- **Review Entire Trash** after a junk cleanup shows older items too. Check names and sizes before confirming permanent deletion. Havus skips new or replaced top-level items that weren’t reviewed.
- Overview and the sidebar use the same four groups. **Scan Junk** still checks only System Junk and Developer Junk. **Resume Review** takes you back to pending selections.
- Scans show progress and explain unavailable items. You can reselect retryable failures without repeating successful moves.
- Setup makes it clearer that Full Disk Access is optional. Settings explains which excluded items Disk Map can still count, and Cleanup History explains how to restore files from Finder.
- Large & Old Files spends less time checking folders that contain many matches. With long lists, you can move between files with the arrow keys and change your selection without Havus counting the whole list again.

### Fixed
- If you exclude a file while uninstalling or resetting an app, Havus skips it and any folder containing it that’s still waiting to move. Removing the exclusion won’t put it back in the queue.
- You can select Firefox cookies in Browser Privacy even if Firefox leaves an empty log file behind when you quit.
- Startup Items no longer labels unreadable settings as unused. Check the file in Finder before deciding whether to move it.
- If you build Havus from source with `make run`, checking for updates shows the latest public release instead of comparing it to a placeholder version.
- Moving a file in one tool removes outdated choices in other tools. Large & Old Files skips changed files and blocks mounted disk images and images whose status is unknown.
- A failed uninstall leaves app data in place. If only some leftovers moved, you’ll see a warning instead of “All done!” Resetting an app is a separate choice.
- If you add an exclusion while Old Installers or Project Cleanup is checking a file or folder, Havus skips that item. You can still move the other items you selected to the Trash.
- System Junk and Developer Junk skip items you exclude while they’re waiting to be moved or permanently deleted. Removing the exclusion won’t put them back in the queue.
- Retrying one skipped junk item keeps the other failures available for review. VoiceOver labels for Select Again include the path so you can tell files with the same name apart.

## [0.7.0] - 2026-12-13
Havus lets you review browser caches separately and keep an optional history of cleanups on your Mac.

### Added
- Cleanup History can keep the last 50 summaries on this Mac, without file names or paths. Recording is off by default.
- Browser Privacy lets you move selected browser caches to the Trash after quitting the browser, separately from System Junk, and shows how to clear history, cookies and site data in the browser itself.

### Changed
- Overview groups the tools into Clean Up and Manage, previews junk results, marks incomplete scans and shows whether Cleanup History is on. Scan Junk checks only system and developer junk.
- Junk cleanup counts the files and folders behind grouped rows. The confirmation separates permanent deletions from moves to the Trash.
- Browser cache controls name the browser for VoiceOver. Selection changes and file navigation respect Reduce Motion.
- Browser Privacy separates available caches from those in use. Review the selected profiles or large files before moving anything to the Trash.
- Cancelling a new large-file search restores the previous filters and selection. Rescanning Disk Map returns to the nearest folder still listed.
- The welcome sheet has a Back button and spells out the choices for permissions and update checks.
- Browser Privacy, System Junk and Developer Junk keep your results after cleanup instead of asking you to scan again. Cancelling a rescan restores your review.
- Removing only an app's leftovers keeps the app and its remaining files in view. Large & Old Files and Startup Items show what you moved to the Trash even when it was the last item.

### Fixed
- Junk scans skip folders they can't read in full and say when the scan is incomplete, even when nothing else was found.
- Large & Old Files reports skipped media libraries even when there are no matches. The Uninstaller fits the minimum window width.
- The Trash still shows up when it contains only empty folders or zero-byte files. Removing a startup item now marks an older disk map as out of date.

## [0.6.0] - 2026-12-09
Havus has a new icon, and its code is now licensed under the GNU GPL v3.0.

### Changed
- A new app icon: a Mac pointer whose stem turns into a broom handle, on a white rounded square, the same mark as on havus.web.id.
- Havus's code is now licensed under the GNU GPL v3.0 instead of MIT.

## [0.5.0] - 2026-12-08
Havus checks for new versions on its own, and counts how many Macs use it without knowing which ones.

### Added
- havus.web.id counts the daily update checks to learn how many Macs use Havus. A check carries no ID, only Havus's and macOS's versions, the day, and whether it's the install's first counted check ever, that week or that month; the site looks up the country from the address, then forgets the address and keeps only daily counts.
- If the check was on, Havus says so once before its first check here, with Turn Off next to OK; new users see the same on the last step of the welcome sheet.

### Changed
- The daily update check is on by default and asks havus.web.id instead of GitHub; if you turned it off or answered No Thanks, it stays off.
- Check for Updates… isn't counted on a day that was already counted, or when the daily check is off.

## [0.4.1] - 2026-11-30
Bug fixes in the Uninstaller and the junk pages, and a few tighter safety checks.

### Added
- In System Junk and Developer Junk, rows that stand for a whole folder, such as Trash contents and Homebrew cache, have Show in Finder in their right-click menu, which selects everything the row would remove.

### Fixed
- The Uninstaller reads the list of apps again whenever you open it or come back to Havus, so an app you just installed shows up and one you moved to the Trash in Finder is gone; removing such an app used to fail.
- Removing an app in the Uninstaller stops its launch agents right away, instead of leaving them running until you log out.
- When a cleanup can't remove every file, such as a locked file in the Trash, the summary counts what it did remove instead of saying "That didn't work".
- Scan All on Overview waits until a cleanup is done; a scan started during a cleanup could lose its results.
- The copy of a crash report you can attach also hides your user name where the report names your home folder on its own.
- The last check before every removal recognizes protected folders, such as Documents and Library, in any letter case, as macOS does; Havus never asked to remove such a path, so this is a precaution.

## [0.4.0] - 2026-11-09
Havus shows which folders take up the most space, turns off programs that start on their own, and comes with a new look.

### Added
- Disk Map shows which folders take up the most space, biggest first and hidden ones included, without removing anything; your last map opens right away, and files that live only in iCloud Drive or another cloud folder are never downloaded.
- Startup Items lists the launch agents in your Library, with the app each one belongs to and when it runs, and lets you turn one off or back on, or move it to the Trash.
- Quick Look in Large & Old Files: click a file and press Space, and move through the list with the arrow keys, like in Finder.
- Settings → General turns the update check on or off, checks right away, says whether Full Disk Access is on, and opens Language & Region.
- After a crash, Havus offers to report it the next time it opens, in a GitHub issue or an email you send yourself, and shows the crash report and its own log, with file paths and app names hidden, for you to attach; Help → Report a Problem… does the same at any time.
- A short welcome for new users: what Havus will and won't do, how to turn on Full Disk Access, and whether to hear about new versions.
- Hide Sidebar in the View menu, with ⌃⌘S.

### Changed
- A new look: every page shares one layout with its actions in the toolbar, Overview shows where each of the six tools stands, Scan All scans system and developer junk in one go, and About Havus is a page at the foot of the sidebar.

### Fixed
- In the Uninstaller, files that only look like an app's, such as the settings of Google Chrome for Testing when you remove Google Chrome, start unticked and are marked May be another app's.
- Without Full Disk Access, Disk Map and Large & Old Files leave your Photos library and Music folders alone, so macOS asks about fewer folders, and both pages say beforehand which ones it will ask about.
- When nothing could be removed, the junk pages and the Uninstaller say why instead of "All done!", and Large & Old Files says how many files it skipped and why.
- Text no longer gets cut short in narrow windows, and sizes stay on one line.
- The Indonesian text names macOS settings the way an Indonesian Mac shows them, such as Privasi & Keamanan.
- When Havus runs in English, its links to what's new open the English changelog.

## [0.3.0] - 2026-11-05
Havus speaks English, lets you protect files and folders from every cleanup, and keeps Full Disk Access when you update.

### Added
- English: Havus uses Indonesian or English, whichever comes first in System Settings → General → Language & Region, and Indonesian when neither is on the list.
- Exclusions: files and folders on this list, and everything inside them, never show up in scan results and are never moved to the Trash or deleted; add them in Settings → Exclusions, or right-click an item in a scan result and choose Add to Exclusions.
- Leftovers in the Uninstaller have Show in Finder in their right-click menu.

### Changed
- Every release is signed with the same Havus certificate, so Full Disk Access stays on when you update; you turn it on one last time for 0.3.0.

### Fixed
- In the Uninstaller, a leftover folder that macOS won't let Havus read says Can't be read instead of "0 bytes", one it can only partly read shows its size with a "+", and a card explains that Full Disk Access lets Havus read them all.

## [0.2.0] - 2026-11-05
Havus can tell you when a new version is out.

### Added
- An update check, off until you turn it on: Overview asks once, then Havus checks the latest version number at most once a day without sending anything about you or your Mac, and links to what's new on havus.web.id; Havus → Check for Updates… checks right away.

### Fixed
- VoiceOver reads each checkbox's item name, size and state, and groups offer Select All as a named action.
- In Large & Old Files, changing Minimum size or Last opened searches again right away, instead of leaving the old results on screen.
- Sizes below 1 kB say "byte" instead of "bita".
- Orange and red tags are easier to read in light mode.

## [0.1.0] - 2026-11-02
The first release of Havus, a lightweight, open-source Mac cleaner that minds its own business: it runs locally, with no account, no ads and no network access, and its interface is in casual Indonesian.

### Added
- System Junk: app caches and logs, Mail attachments you opened, iPhone and iPad update files, and the Trash.
- Developer Junk: Xcode DerivedData, Archives, Device Support and Previews, Simulator caches, and the caches of Homebrew, npm, Yarn, pnpm, CocoaPods, SwiftPM, pip, Go, Gradle, Bun and Cargo.
- Uninstaller: removes an app together with its leftovers, or only the leftovers.
- Large & Old Files: finds big files you rarely open, using the Spotlight index.
- You review everything before it's removed, and everything goes to the Trash first, except when you empty the Trash on purpose.

[Unreleased]: https://github.com/Nyetokid/Havus/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/Nyetokid/Havus/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/Nyetokid/Havus/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/Nyetokid/Havus/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/Nyetokid/Havus/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/Nyetokid/Havus/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/Nyetokid/Havus/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Nyetokid/Havus/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Nyetokid/Havus/releases/tag/v0.1.0
