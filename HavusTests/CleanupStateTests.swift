import Foundation
import HavusCore
import Testing
import os

@testable import Havus

@MainActor
struct CleanupStateTests {
    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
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
        navigator.selection = .systemJunk
        await Task.yield()
        #expect(model.phase == .results)
        #expect(model.visibleResults.first?.items == [item])
        #expect(model.expanded == [.userCaches])
        #expect(model.selection.isEmpty)
    }

    @Test func partialCleanupKeepsFailuresAndDoesNotPickUpNewFiles() async throws {
        let home = try Fixture()
        try home.file("Library/Caches/Homebrew/one")
        try home.file("Library/Caches/Homebrew/two")
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(method == .moveToTrash)
            if url.lastPathComponent == "two" { throw CocoaError(.fileWriteNoPermission) }
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        try home.file("Library/Caches/Homebrew/new")
        model.clean()
        try await waitUntil { model.phase == .results }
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
        model.emptyTrash()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.trashNeedsPermission == true)
        #expect(model.removals == 0)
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
        model.emptyTrash()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.deletedCount == 1)
        #expect(model.removals == 1)
        #expect(!model.hasItems)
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
        model.filters.minimumSize = .gb1
        model.filtersChanged()
        try await waitUntil { model.phase == .results }
        #expect(model.selection.isEmpty && model.files.isEmpty)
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

private final class Fixture {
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
