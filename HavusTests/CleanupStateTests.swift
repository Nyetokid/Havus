import Foundation
import HavusCore
import Testing
import os

@testable import Havus

@MainActor
struct CleanupStateTests {
    func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
    }

    @Test func overviewScanAndCancelOnlyAffectTheTwoJunkPages() async throws {
        let home = try Fixture()
        try home.file("Downloads/test.pkg")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = OverviewTools(
            systemJunk: JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)),
            developerJunk: JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)),
            browserPrivacy: BrowserPrivacyModel(scanner: BrowserCacheScanner(home: home.url), locate: { _ in nil }),
            installers: InstallerModel(scanner: InstallerScanner(home: home.url, attachedImages: { [] })),
            projects: ProjectCleanerModel(scanner: ProjectScanner(home: home.url)), uninstaller: UninstallerModel(),
            largeFiles: LargeFilesModel(home: home.url, usesSpotlight: false),
            duplicates: DuplicateFilesModel(scanner: DuplicateScanner(home: home.url)),
            diskUsage: DiskUsageModel(savedMap: home.url.appending(path: "map"), defaults: defaults, home: home.url),
            startupItems: StartupItemsModel(), history: CleanupHistory(defaults: defaults))
        #expect(tools.canScanJunk && !tools.scanningJunk)
        tools.installers.setAge(.all)
        tools.installers.scan()
        tools.toggleJunkScan()
        #expect(tools.activity(for: .systemJunk) == .scanning && tools.activity(for: .developerJunk) == .scanning)
        #expect(tools.scanningJunk && !tools.canScanJunk)
        tools.toggleJunkScan()
        #expect(tools.canScanJunk && tools.activity(for: .installers) == .scanning)
        try await waitUntil { tools.installers.phase == .results }
        let installer = try #require(tools.installers.items.first)
        tools.installers.toggle(installer)
        tools.toggleJunkScan()
        try await waitUntil { tools.systemJunk.phase == .results && tools.developerJunk.phase == .results }
        #expect(tools.installers.selected == [installer])
        #expect(tools.projects.phase == .idle && tools.browserPrivacy.phase == .idle)
        #expect(tools.duplicates.phase == .idle && tools.largeFiles.phase == .idle && tools.diskUsage.phase == .idle)
        #expect(tools.removalCounts.allSatisfy { $0 == 0 })
    }

    @Test func cancelledRescanRestoresReviewAcrossNavigation() async throws {
        let home = try Fixture()
        try home.file("Library/Caches/example/blob")
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url))
        let navigator = Navigator()
        navigator.selection = .systemJunk
        model.scan()
        try await waitUntil { model.phase == .results }
        let item = try #require(model.selectedItems.first)
        model.toggle(item)
        model.expanded = [.userCaches]
        model.scan()
        navigator.selection = .overview
        model.cancel()
        navigator.goBack()
        await Task.yield()
        #expect(navigator.selection == .systemJunk)
        #expect(model.phase == .results)
        #expect(model.visibleResults.first?.items == [item])
        #expect(model.expanded == [.userCaches])
        #expect(model.selection.isEmpty)
    }

    @Test func partialCleanupKeepsFailuresAndDoesNotPickUpNewFiles() async throws {
        let home = try Fixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        try home.file("Library/Caches/Homebrew/one")
        try home.file("Library/Caches/Homebrew/two")
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(method == .moveToTrash)
            if url.lastPathComponent == "two" { throw CocoaError(.fileWriteNoPermission) }
        }
        model.history = history
        model.scan()
        try await waitUntil { model.phase == .results }
        #expect(history.entries.isEmpty)
        try home.file("Library/Caches/Homebrew/new")
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(history.entries.count == 1)
        #expect(history.entries.first?.source == .developerJunk)
        #expect(history.entries.first?.summary == model.lastCleanup)
        #expect(model.lastCleanup?.trashedCount == 1)
        #expect(model.lastCleanup?.failedCount == 1)
        #expect(model.removals == 1)
        #expect(model.selection.isEmpty)
        #expect(model.visibleResults.first?.items.first?.removalTargets.map(\.lastPathComponent) == ["two"])
    }

    @Test func incompleteGroupStartsUncheckedAndEmptyTrashStopsOnUnreadableItems() async throws {
        let home = try Fixture()
        for path in ["Library/Caches/Homebrew", ".Trash"] {
            try home.file("\(path)/readable")
            try home.file("\(path)/locked/blob")
            try home.lock("\(path)/locked")
        }
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { _, _ in
            Issue.record("An incomplete Trash should not be emptied")
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        #expect(model.isIncomplete && model.hasItems)
        #expect(model.selection.isEmpty)
        let review = await model.scanTrashForReview()
        #expect(review == nil)
        #expect(model.lastCleanup?.trashNeedsPermission == true)
        #expect(model.removals == 0)
    }

    @Test func reviewCountsTargetsInsideGroupsAndSeparatesPermanentDeletions() async throws {
        let home = try Fixture()
        try home.file("Library/Logs/one")
        try home.file("Library/Logs/two")
        try home.file(".Trash/document")
        try home.folder(".Trash/empty")
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { _, _ in
            Issue.record("Reviewing a selection must not remove files")
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        let logs = try #require(model.results.first { $0.id == .userLogs })
        let trash = try #require(model.results.first { $0.id == .trash })
        #expect(model.review.count == 2 && model.review.permanentCount == 0)
        #expect(model.selectionState(of: logs) == .on)
        let log = try #require(logs.items.first)
        model.toggle(log)
        #expect(model.selectionState(of: logs) == .mixed)
        model.toggleAll(in: trash)
        #expect(model.selection.count == 2)
        #expect(model.review.count == 3 && model.review.permanentCount == 2)
        #expect(!model.review.onlyPermanent)
        #expect(model.review.bytes == model.selectedItems.reduce(0) { $0 + $1.size })
        model.toggleAll(in: logs)
        model.toggleAll(in: logs)
        #expect(model.selectionState(of: logs) == .off)
        #expect(model.review.onlyPermanent && model.review.count == 2)
        model.setExclusions(ExclusionList([home.url.appending(path: ".Trash/document")]))
        #expect(model.review == JunkCleanerModel.Review())
        #expect(!model.review.onlyPermanent)
    }

    @Test func emptyFolderInTrashRequiresOptInAndCountsAsRemoved() async throws {
        let home = try Fixture()
        try home.folder(".Trash/empty")
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(url.lastPathComponent == "empty")
            #expect(method == .deletePermanently)
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        #expect(model.hasItems && model.selection.isEmpty)
        #expect(model.totalSize == 0)
        let preview = await model.scanTrashForReview()
        let reviewed = try #require(preview)
        #expect(reviewed.totalSize == 0)
        #expect(model.lastCleanup == nil)
        model.emptyTrash(reviewed)
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.deletedCount == 1)
        #expect(model.removals == 1)
        #expect(!model.hasItems)
    }

    @Test func trashShortcutOnlyDeletesReviewedTargetsAndKeepsOtherSelections() async throws {
        let home = try Fixture()
        try home.file("Library/Logs/keep-selected")
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(url.lastPathComponent == "reviewed")
            #expect(method == .deletePermanently)
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        let selection = model.selection
        try #require(!selection.isEmpty)
        try home.file(".Trash/reviewed")
        let preview = await model.scanTrashForReview()
        let reviewed = try #require(preview)
        #expect(reviewed.items.flatMap(\.removalTargets).map(\.lastPathComponent) == ["reviewed"])
        #expect(model.lastCleanup == nil && model.removals == 0)
        try home.file(".Trash/added-later")
        model.emptyTrash(reviewed)
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup == CleanupSummary(deletedCount: 1, deletedBytes: reviewed.totalSize))
        #expect(model.selection == selection)
        #expect(!model.visibleResults.contains { $0.id == .trash })
    }

    @Test func developerTrashReviewOnlyRecordsConfirmedCleanup() async throws {
        let home = try Fixture()
        try home.file("Library/Caches/Homebrew/keep-selected")
        try home.file(".Trash/document")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(method == .deletePermanently && url.lastPathComponent == "document")
        }
        model.history = history
        model.scan()
        try await waitUntil { model.phase == .results }
        let selection = model.selection
        try #require(!selection.isEmpty)
        let cancelled = Task { await model.scanTrashForReview() }
        cancelled.cancel()
        let result = await cancelled.value
        #expect(result == nil)
        #expect(model.lastCleanup == nil && model.selection == selection)
        let preview = await model.scanTrashForReview()
        let reviewed = try #require(preview)
        #expect(history.entries.isEmpty && model.removals == 0)
        model.emptyTrash(reviewed)
        try await waitUntil { model.phase == .results }
        #expect(history.entries.map(\.source) == [.systemJunk])
        #expect(history.entries.first?.summary.deletedCount == 1)
        #expect(model.selection == selection && model.removals == 1)
    }

    @Test func trashReviewHonorsExclusionsBeforeAndAfterScanning() async throws {
        let home = try Fixture()
        try home.file(".Trash/first")
        try home.file(".Trash/second")
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { _, _ in
            Issue.record("An excluded Trash item must not be deleted")
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        let first = home.url.appending(path: ".Trash/first")
        let second = home.url.appending(path: ".Trash/second")
        model.setExclusions(ExclusionList([first]))
        let preview = await model.scanTrashForReview()
        let reviewed = try #require(preview)
        #expect(reviewed.items.flatMap(\.removalTargets).map(\.lastPathComponent) == ["second"])
        model.setExclusions(ExclusionList([first, second]))
        model.emptyTrash(reviewed)
        #expect(model.phase == .results && model.lastCleanup == nil)
        let empty = await model.scanTrashForReview()
        #expect(empty == nil)
        #expect(model.lastCleanup == CleanupSummary())
        #expect(model.removals == 0)
    }

    @Test func cancelledFilterChangeRestoresSelection() async throws {
        let home = try Fixture()
        try home.file("Downloads/video", bytes: 51_000_000)
        let model = LargeFilesModel(home: home.url, usesSpotlight: false)
        model.filters.minimumSize = .mb50
        model.search()
        try await waitUntil { model.phase == .results }
        let file = try #require(model.files.first)
        model.toggle(file)
        model.filters.minimumSize = .gb1
        model.filtersChanged()
        model.filters.minimumSize = .mb500
        model.filtersChanged()
        model.cancel()
        #expect(model.filters.minimumSize == .mb50)
        #expect(model.selectedFiles == [file])
        #expect(model.selectedSize == file.size)
        model.filters.minimumSize = .gb1
        model.filtersChanged()
        try await waitUntil { model.phase == .results }
        #expect(model.selection.isEmpty && model.files.isEmpty)
        #expect(model.selectedSize == 0)
    }

    @Test func largeFileNavigationKeepsHighlightSeparateFromSelection() async throws {
        let home = try Fixture()
        try home.file("Downloads/one", bytes: 51_000_000)
        try home.file("Downloads/two", bytes: 52_000_000)
        let model = LargeFilesModel(home: home.url, usesSpotlight: false)
        model.filters.minimumSize = .mb50
        model.search()
        try await waitUntil { model.phase == .results }
        try #require(model.files.count == 2)
        let first = model.files[0]
        let last = model.files[1]
        model.topFile = last.id
        model.moveHighlight(by: 0)
        #expect(model.highlightedFile == last)
        model.moveHighlight(by: 1)
        #expect(model.highlightedFile == last)
        model.moveHighlight(by: -1)
        model.moveHighlight(by: -1)
        #expect(model.highlightedFile == first && model.selection.isEmpty)
        model.toggle(first)
        model.moveHighlight(by: 1)
        #expect(model.highlightedFile == last && model.selectedFiles == [first])
        model.search()
        model.highlight(first)
        model.moveHighlight(by: -1)
        model.toggle(last)
        model.cancel()
        #expect(model.highlightedFile == last && model.selectedFiles == [first])
        model.setExclusions(ExclusionList([last.url]))
        model.highlight(last)
        #expect(model.highlightedFile == nil && model.selectedFiles == [first])
        #expect(model.lastRemoval == nil && model.removals == 0)
    }

    @Test func largeFileTotalsFollowSelectionExclusionsAndChangedFiles() async throws {
        let home = try Fixture()
        try home.file("Downloads/first", bytes: 51_000_000)
        try home.file("Downloads/second", bytes: 52_000_000)
        let model = LargeFilesModel(home: home.url, usesSpotlight: false)
        model.filters.minimumSize = .mb50
        model.search()
        try await waitUntil { model.phase == .results }
        try #require(model.files.count == 2)
        let first = model.files[0]
        let second = model.files[1]
        #expect(model.totalSize == first.size + second.size)
        model.toggle(first)
        model.toggle(second)
        #expect(model.selectedSize == model.totalSize)
        model.toggle(first)
        #expect(model.selectedSize == second.size)
        model.clearSelection()
        #expect(model.selection.isEmpty && model.selectedSize == 0)
        model.toggle(first)
        model.toggle(second)
        model.topFile = first.id
        model.setExclusions(ExclusionList([first.url]))
        model.toggle(first)
        #expect(model.topFile == nil && model.results.urls == [second.url])
        #expect(model.results.index(of: second.url) == 0)
        #expect(model.selectedSize == second.size && model.totalSize == second.size)
        model.search()
        try await waitUntil { model.phase == .results }
        #expect(model.selectedFiles == [second])
        model.highlight(second)
        #expect(model.highlightedFile == second)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: second.url.path(percentEncoded: false))
        model.search()
        try await waitUntil { model.phase == .results }
        #expect(model.files.count == 1 && model.selection.isEmpty)
        #expect(model.highlightedFile == nil)
        model.toggle(second)
        #expect(model.selection.isEmpty && model.selectedSize == 0)
    }

    @Test func diskChangesUseCompletedHomeScansAndRetentionIsOptional() async throws {
        let home = try Fixture()
        let storage = try Fixture()
        let file = storage.url.appending(path: "DiskMap.plist")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = DiskUsageModel(savedMap: file, defaults: defaults, home: home.url)
        try home.file("Downloads/first")
        model.scan()
        try await waitUntil { model.phase == .results }
        let baseline = try #require(model.mapDate)
        #expect(!model.keepsPreviousMap && model.comparison == nil)
        try home.file("Downloads/second", bytes: 32_768)
        model.scan()
        try await waitUntil { model.phase == .results }
        await model.pendingSave?.value
        #expect(model.previousMap?.date == baseline)
        #expect(model.comparison?.changes.map(\.id) == ["Downloads"])
        #expect(DiskUsageSnapshot.loadMaps(from: file, of: home.url)?.previous == nil)
        let latest = try #require(model.mapDate)
        model.scan()
        model.cancel()
        await Task.yield()
        #expect(model.mapDate == latest && model.previousMap?.date == baseline)
        model.setKeepsPreviousMap(true)
        await model.pendingSave?.value
        let reopened = DiskUsageModel(savedMap: file, defaults: defaults, home: home.url)
        reopened.showSavedMap()
        try await waitUntil { reopened.phase == .results }
        #expect(reopened.keepsPreviousMap && reopened.previousMap?.date == baseline)
        #expect(reopened.comparison?.delta == model.comparison?.delta)
        reopened.setKeepsPreviousMap(false)
        reopened.setKeepsPreviousMap(true)
        reopened.setKeepsPreviousMap(false)
        await reopened.pendingSave?.value
        let saved = try #require(DiskUsageSnapshot.loadMaps(from: file, of: home.url))
        #expect(saved.previous == nil && saved.latest.date == latest)
        #expect(!reopened.saveFailed)
    }

    @Test func storageInsightsUseTheSavedHomeMapEvenInsideANestedFolder() async throws {
        let home = try Fixture()
        let storage = try Fixture()
        let file = storage.url.appending(path: "DiskMap.plist")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try home.file("Library/Developer/Xcode/build")
        try home.file("Downloads/video")
        let root = DiskUsageScanner(detailThreshold: 0).scan(home.url)
        let disk = DiskSpace(volumeName: "Local", totalBytes: 1_000_000, availableBytes: 300_000)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try DiskUsageSnapshot(root: root, date: date, hadFullDiskAccess: true, disk: disk).save(to: file)
        let model = DiskUsageModel(savedMap: file, defaults: defaults, home: home.url)
        model.display = .insights
        model.showSavedMap()
        try await waitUntil { model.phase == .results }
        let insights = try #require(model.insights)
        #expect(insights.disk == disk && insights.mappedBytes == root.bytes)
        let source = try #require(insights.buckets.first { $0.id == .developer }?.sources.first)
        try #require(source.canExplore)
        try home.file("Library/Developer/new-file")
        model.explore(source)
        #expect(model.display == .size && model.current?.id == source.id)
        #expect(model.path.suffix(2).map(\.name) == ["Library", "Developer"])
        #expect(model.current?.bytes == source.bytes && model.openedScans.isEmpty)
        #expect(model.insights?.mappedBytes == root.bytes && model.mapDate == date)
        model.setKeepsPreviousMap(true)
        await model.pendingSave?.value
        #expect(DiskUsageSnapshot.load(from: file, of: home.url)?.disk == disk)
    }

    @Test func duplicateSelectionKeepsOneCopyAndExclusionsInvalidateReview() async throws {
        let home = try Fixture()
        for name in ["a", "b", "c"] { try home.file("Files/\(name)") }
        let folder = home.url.appending(path: "Files")
        let model = DuplicateFilesModel(scanner: DuplicateScanner(home: home.url)) { _, _ in
            Issue.record("Reviewing copies must not remove anything")
        }
        model.scan(in: [folder])
        try await waitUntil { model.phase == .results }
        let group = try #require(model.groups.first)
        try #require(group.files.count == 3)
        #expect(model.selection.isEmpty && model.selectedSize == 0)
        for file in group.files { model.toggle(file, in: group) }
        #expect(model.selection.count == 2 && model.selectedSize == 2 * group.size)
        #expect(model.review.allSatisfy { $0.kept.id == group.files[2].id })
        model.toggle(group.files[0], in: group)
        model.toggle(group.files[2], in: group)
        #expect(model.review.map(\.kept.id) == [group.id, group.id])
        model.scan(in: [folder])
        model.cancel()
        await Task.yield()
        #expect(model.selection.count == 2 && model.roots == [folder])
        model.setExclusions(ExclusionList([group.id]))
        #expect(model.groups.first?.files.count == 2)
        #expect(model.selection.isEmpty && model.review.isEmpty && model.selectedSize == 0)
        model.toggle(group.files[0], in: group)
        model.clean()
        #expect(model.lastCleanup == nil && model.removals == 0)
    }

    @Test func duplicateCleanupSkipsChangedKeeperAndRecordsPartialSuccess() async throws {
        let home = try Fixture()
        try home.file("Files/one")
        try home.file("Files/two")
        try home.file("Files/three", bytes: 30_000)
        try home.file("Files/four", bytes: 30_000)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        let model = DuplicateFilesModel(scanner: DuplicateScanner(home: home.url)) { url, method in
            #expect(url.lastPathComponent == "one" && method == .moveToTrash)
        }
        model.history = history
        model.scan(in: [home.url.appending(path: "Files")])
        try await waitUntil { model.phase == .results }
        try #require(model.groups.count == 2)
        for group in model.groups { model.toggle(group.files[0], in: group) }
        try #require(model.review.count == 2)
        try home.file("Files/three", bytes: 123)
        try home.file("Files/another")
        model.clean()
        try await waitUntil { model.phase == .results }
        let summary = try #require(model.lastCleanup)
        #expect(summary == CleanupSummary(trashedCount: 1, trashedBytes: 8192, failedCount: 1))
        #expect(model.removals == 1 && model.groups.isEmpty)
        #expect(model.selection.isEmpty && model.selectedSize == 0)
        #expect(history.entries.map(\.source) == [.duplicates])
        #expect(history.entries.first?.summary == summary)
    }

    @Test func projectReviewProtectsRecentItemsAndRestoresSelectionAfterCancel() async throws {
        let home = try Fixture()
        let folder = home.url.appending(path: "Projects")
        for project in ["site", "other"] {
            try home.file("Projects/\(project)/package.json")
            try home.file("Projects/\(project)/.next/build-manifest.json")
            try home.file("Projects/\(project)/.next/cache/data")
        }
        let recent = ProjectCleanerModel(scanner: ProjectScanner(home: home.url)) { _, _ in
            Issue.record("Recent work should not be moved")
        }
        recent.scan(in: folder)
        try await waitUntil { recent.phase == .results }
        let active = try #require(recent.items.first)
        recent.toggle(active)
        recent.clean()
        #expect(recent.selection.isEmpty && recent.availableSize == 0 && recent.lastCleanup == nil)

        let later = Date(timeIntervalSinceNow: 10 * 86_400)
        let model = ProjectCleanerModel(scanner: ProjectScanner(home: home.url, now: { later })) { _, _ in
            Issue.record("Changing folders should not move anything")
        }
        model.scan(in: folder)
        try await waitUntil { model.phase == .results }
        #expect(model.groups.count == 2 && model.selection.isEmpty)
        let item = try #require(model.items.first)
        model.toggle(item)
        model.scan(in: item.project)
        model.cancel()
        await Task.yield()
        #expect(model.root == folder && model.selected == [item])
        model.setExclusions(ExclusionList([item.url.appending(path: "data")]))
        model.toggle(item)
        #expect(model.selection.isEmpty && model.groups.count == 1)
    }

    @Test func projectCleanupKeepsChangesAndRecordsOnlyConfirmedWork() async throws {
        let home = try Fixture()
        for name in [
            "package.json", "package-lock.json", "node_modules/a.js", "node_modules/.package-lock.json",
            ".next/build-manifest.json", ".next/cache/file",
        ] {
            try home.file("site/\(name)")
        }
        let later = Date(timeIntervalSinceNow: 10 * 86_400)
        let model = ProjectCleanerModel(scanner: ProjectScanner(home: home.url, now: { later })) { url, method in
            #expect(url.lastPathComponent == "node_modules" && method == .moveToTrash)
        }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        model.history = history
        model.scan(in: home.url.appending(path: "site"))
        try await waitUntil { model.phase == .results }
        try #require(model.groups.count == 1 && model.items.count == 2)
        #expect(history.entries.isEmpty)
        for item in model.items { model.toggle(item) }
        try home.file("site/.next/cache/changed")
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.trashedCount == 1 && model.lastCleanup?.failedCount == 1)
        #expect(model.items.map(\.kind) == [.next] && model.selection.isEmpty)
        #expect(model.removals == 1 && model.availableSize == 0)
        #expect(history.entries.map(\.source) == [.projects])
    }

    @Test func installerReviewIsOptInAndCannotKeepHiddenSelections() async throws {
        let home = try Fixture()
        try home.file("Downloads/Tool.pkg")
        try home.file("Downloads/Personal.dmg")
        let model = InstallerModel(scanner: InstallerScanner(home: home.url, attachedImages: { nil })) { _, _ in
            Issue.record("Review must not move files")
        }
        model.scan(at: Date(timeIntervalSinceNow: 10 * 86_400))
        try await waitUntil { model.phase == .results }
        #expect(model.age == .month && model.visible.isEmpty)
        model.setAge(.week)
        let pkg = try #require(model.visible.first { $0.url.pathExtension == "pkg" })
        let image = try #require(model.visible.first { $0.url.pathExtension == "dmg" })
        model.toggle(image)
        #expect(model.selection.isEmpty && model.availableSize == pkg.size)
        model.toggle(pkg)
        model.scan()
        model.cancel()
        #expect(model.phase == .results && model.selected == [pkg])
        model.setAge(.quarter)
        model.setAge(.all)
        #expect(model.selection.isEmpty && model.visible.count == 2)
        model.toggle(pkg)
        model.setExclusions(ExclusionList([pkg.url]))
        model.toggle(pkg)
        model.clean()
        #expect(model.selected.isEmpty && model.selection.isEmpty)
        #expect(model.removals == 0 && model.lastCleanup == nil)
    }

    @Test func installerCleanupSkipsChangesAndRecordsOnlyActualMoves() async throws {
        let home = try Fixture()
        try home.file("Downloads/Tool.pkg")
        try home.file("Downloads/Changed.xip")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        let model = InstallerModel(scanner: InstallerScanner(home: home.url, attachedImages: { [] })) { url, method in
            #expect(url.lastPathComponent == "Tool.pkg" && method == .moveToTrash)
        }
        model.history = history
        model.setAge(.all)
        model.scan()
        try await waitUntil { model.phase == .results }
        try #require(model.visible.count == 2)
        for item in model.visible { model.toggle(item) }
        try home.file("Downloads/Changed.xip", bytes: 16_384)
        try home.file("Downloads/Later.pkg")
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.trashedCount == 1 && model.lastCleanup?.failedCount == 1)
        #expect(model.removals == 1 && model.selection.isEmpty)
        #expect(model.visible.map(\.url.lastPathComponent) == ["Changed.xip"])
        #expect(history.entries.map(\.source) == [.installers])
        #expect(history.entries.first?.summary == model.lastCleanup)
        let stale = try #require(model.visible.first)
        model.toggle(stale)
        #expect(model.selection.isEmpty && model.availableSize == 0)
        model.scan()
        try await waitUntil { model.phase == .results }
        #expect(model.skipped.isEmpty && model.selection.isEmpty)
        model.toggle(stale)
        #expect(model.selection.isEmpty)
    }

    @Test func browserCleanupRecordsOnlyWorkStartedWhileEnabled() async throws {
        let home = try Fixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        for profile in ["Default", "Profile 2", "Profile 3"] {
            try home.file("Library/Caches/Google/Chrome/\(profile)/Cache/blob")
        }
        let model = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .chrome ? home.url : nil },
            runningCheck: { _ in false }, operation: { _, method in #expect(method == .moveToTrash) })
        model.history = history
        model.scan(hasFullDiskAccess: false)
        try await waitUntil { model.phase == .results }
        let items = try #require(model.rows.first?.items)
        try #require(items.count == 3)
        model.toggle(items[0])
        model.clean()
        history.enabled = true
        try await waitUntil { model.phase == .results }
        #expect(history.entries.isEmpty)

        model.toggle(items[1])
        model.clean()
        history.clear()
        try await waitUntil { model.phase == .results }
        #expect(history.entries.isEmpty)

        model.toggle(items[2])
        model.clean()
        try await waitUntil { model.phase == .results }
        let saved = CleanupHistory(defaults: defaults).entries
        #expect(saved.map(\.source) == [.browserPrivacy])
        #expect(saved.first?.summary == CleanupSummary(trashedCount: 1, trashedBytes: items[2].size))
        #expect(model.removals == 3)
    }

    @Test func browserProfileReviewOnlyMovesUnchangedSelections() async throws {
        let home = try Fixture()
        let profile = "Library/Application Support/Google/Chrome/Default"
        for file in ["Preferences", "History", "Cookies", "IndexedDB/https_example.test_0.indexeddb.leveldb/CURRENT"] {
            try home.file("\(profile)/\(file)")
        }
        let moved = OSAllocatedUnfairLock(initialState: [URL]())
        let model = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .chrome ? home.url : nil },
            runningCheck: { _ in false },
            operation: { url, method in
                #expect(method == .moveToTrash)
                moved.withLock { $0.append(url) }
            })
        model.scan(hasFullDiskAccess: false)
        try await waitUntil { model.phase == .results }
        let items = try #require(model.rows.first?.items)
        try #require(items.map(\.kind) == [.history, .cookies, .siteData])
        #expect(model.selection.isEmpty)
        model.toggle(items[0])
        model.toggle(items[1])
        try home.file("\(profile)/History-wal")
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(moved.withLock { $0 } == [items[1].url])
        #expect(model.issues == [items[0].id: .changed])
        #expect(model.lastCleanup == CleanupSummary(trashedCount: 1, trashedBytes: items[1].size, failedCount: 1))
        #expect(model.availableSize == items[2].size)
        model.toggle(items[0])
        #expect(model.selection.isEmpty)
        model.toggle(items[2])
        model.invalidate(RemovedPaths([home.url.appending(path: profile)]))
        #expect(model.selection.isEmpty && model.issues.isEmpty && model.availableSize == 0)
    }

    @Test func safariCacheReviewSeparatesStoresWithoutSelectingThem() async throws {
        let home = try Fixture()
        let library = "Library/Containers/com.apple.Safari/Data/Library"
        let ids = [UUID().uuidString, UUID().uuidString]
        try home.file("\(library)/Caches/com.apple.Safari/WebKitCache/entry")
        for id in ids {
            let cache = "\(library)/WebKit/WebsiteDataStore/\(id)/NetworkCache/Version 18"
            try home.file("\(cache)/salt")
            try home.file("\(cache)/Records/content")
        }
        let model = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .safari ? home.url : nil },
            runningCheck: { _ in false }, operation: { _, _ in Issue.record("Review must not move data") })
        model.scan(hasFullDiskAccess: true)
        try await waitUntil { model.phase == .results }
        let items = try #require(model.rows.first?.items)
        #expect(items.count == 3 && model.selection.isEmpty)
        for id in ids {
            let item = try #require(items.first { $0.profile == id })
            #expect(item.reviewTitle.contains(id))
            model.toggle(item)
            #expect(model.selectedItems.map(\.id) == [item.id])
            model.setExclusions(ExclusionList([item.url]))
            #expect(model.selection.isEmpty)
        }
    }

    @Test func firefoxFormHistoryIsOptInPerProfile() async throws {
        let home = try Fixture()
        let root = "Library/Application Support/Firefox/Profiles"
        for profile in ["personal.default", "work.default"] {
            for file in ["prefs.js", "cookies.sqlite", "formhistory.sqlite", "places.sqlite"] {
                try home.file("\(root)/\(profile)/\(file)")
            }
        }
        try home.file("\(root)/work.default/cookies.sqlite-wal", bytes: 0)
        let expected = home.url.appending(path: "\(root)/work.default/formhistory.sqlite")
        let model = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .firefox ? home.url : nil },
            runningCheck: { _ in false },
            operation: { url, method in
                #expect(method == .moveToTrash)
                #expect(url == expected)
            })
        model.scan(hasFullDiskAccess: false)
        try await waitUntil { model.phase == .results }
        let items = try #require(model.rows.first?.items)
        #expect(model.selection.isEmpty)
        #expect(Set(items.map(\.reviewTitle)).count == 4)
        let forms = try #require(items.first { $0.profile == "work.default" && $0.kind == .formHistory })
        model.toggle(forms)
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(model.cleared == [forms.id])
        #expect(model.lastCleanup == CleanupSummary(trashedCount: 1, trashedBytes: forms.size))
    }

    @Test func browserReopenedAfterReviewIsSkipped() async throws {
        let home = try Fixture()
        try home.file("Library/Caches/Google/Chrome/Default/Cache/blob")
        let running = OSAllocatedUnfairLock(initialState: false)
        let model = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .chrome ? home.url : nil },
            runningCheck: { _ in running.withLock { $0 } },
            operation: { _, _ in Issue.record("A running browser's cache was offered for removal") })
        model.scan(hasFullDiskAccess: false)
        try await waitUntil { model.phase == .results }
        let item = try #require(model.rows.first?.items.first)
        #expect(model.selection.isEmpty)
        model.toggle(item)
        model.scan(hasFullDiskAccess: false)
        model.cancelScan()
        #expect(model.selection == [item.id])
        running.withLock { $0 = true }
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.failedCount == 1)
        #expect(model.selection.isEmpty && model.cleared.isEmpty)
        #expect(model.availableSize == 0 && model.inUseSize == item.size)
    }
}

final class Fixture {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        .resolvingSymlinksInPath()

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    private var locked: [String] = []

    func lock(_ path: String) throws {
        let folder = url.appending(path: path).path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
        locked.append(folder)
    }

    deinit {
        for path in locked { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }
        try? FileManager.default.removeItem(at: url)
    }

    func folder(_ path: String) throws {
        try FileManager.default.createDirectory(at: url.appending(path: path), withIntermediateDirectories: true)
    }

    func file(_ path: String, bytes: Int = 8192) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: file)
    }
}
