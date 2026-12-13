import Foundation
import HavusCore
import Testing
import os

@testable import Havus

extension CleanupStateTests {
    // Each case holds a worker until the main actor updates exclusions. Don't let parallel cases
    // occupy the entire cooperative pool on small CI runners.
    @Test(.serialized, arguments: [FileRemover.Method.moveToTrash, .deletePermanently], [false, true])
    func junkExclusionRevokesOnlyTheQueuedTarget(_ method: FileRemover.Method, removeExclusion: Bool) async throws {
        let home = try Fixture()
        let permanent = method == .deletePermanently
        let folder = permanent ? ".Trash" : "Library/Caches/Homebrew"
        for name in ["one", "two", "three"] { try home.file("\(folder)/\(name)/data") }
        let attempts = OSAllocatedUnfairLock(initialState: [URL]())
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        let model = JunkCleanerModel(
            group: permanent ? .system : .developer, scanner: JunkScanner(home: home.url)
        ) { url, action in
            #expect(action == method)
            let first = attempts.withLock {
                $0.append(url)
                return $0.count == 1
            }
            if first && resume.wait(timeout: .now() + 10) == .timedOut {
                Issue.record("Timed out waiting for the new exclusion")
            }
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        if permanent { model.toggleAll(in: try #require(model.results.first { $0.id == .trash })) }
        let targets = model.selectedItems.flatMap(\.removalTargets)
        try #require(targets.count == 3)
        if permanent { model.deleteSelectedTrash() } else { model.clean() }
        try await waitUntil { attempts.withLock { !$0.isEmpty } }
        // Protect a descendant. Even a temporary exclusion invalidates the old review.
        model.setExclusions(ExclusionList([targets[1].appending(path: "data")]))
        if removeExclusion { model.setExclusions(ExclusionList()) }
        resume.signal()
        try await waitUntil { model.phase == .results }
        #expect(attempts.withLock { $0 } == [targets[0], targets[2]])
        #expect(model.lastCleanup?.failedCount == 1)
        #expect(model.lastCleanup?.deletedCount == (permanent ? 2 : 0))
        #expect(model.lastCleanup?.trashedCount == (permanent ? 0 : 2))
        #expect(model.selection.isEmpty && model.issues.isEmpty && !model.hasItems)
    }

    private func reviewedUninstall(_ home: Fixture, operation: @escaping FileRemover.Operation) async throws
        -> UninstallerModel
    {
        let apps = home.url.appending(path: "Applications")
        let id = "example.havus.queue"
        try home.folder("Applications/Demo.app/Contents")
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        try plist.write(to: apps.appending(path: "Demo.app/Contents/Info.plist"))
        for folder in ["Application Support", "Caches", "Logs", "WebKit", "Containers"] {
            try home.file("Library/\(folder)/\(id)/data")
        }
        let model = UninstallerModel(
            catalog: AppCatalog(searchRoots: [apps]), finder: LeftoverFinder(home: home.url), operation: operation)
        model.loadApps()
        try await waitUntil { !model.isLoadingApps }
        model.select(try #require(model.apps.first).id)
        try await waitUntil { !model.isLoadingLeftovers }
        try #require(model.selectedLeftovers.count == 5)
        return model
    }

    @Test func excludingTheQueuedAppNeverTurnsUninstallIntoReset() async throws {
        let home = try Fixture()
        let model = try await reviewedUninstall(home) { _, _ in Issue.record("Moved an excluded app or its data") }
        let app = try #require(model.selectedApp)
        model.removeSelection()
        // Revoke consent before the main actor hands the batch to its worker.
        model.setExclusions(ExclusionList([app.url]))
        model.setExclusions(ExclusionList())
        try await waitUntil { !model.isRemoving }
        #expect(model.outcome?.appBlocked == true && model.outcome?.reviewChanged == true)
        #expect(model.selectedApp == app && !model.includesApp && model.removals == 0)
        #expect(model.leftovers.count == 5 && model.leftoverSelection.isEmpty)
    }

    @Test(.serialized, arguments: [true, false])
    func uninstallerRevokesQueuedLeftoversEvenAfterUnprotectingThem(_ includeApp: Bool) async throws {
        let home = try Fixture()
        let attempts = OSAllocatedUnfairLock(initialState: [URL]())
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        let model = try await reviewedUninstall(home) { url, method in
            #expect(method == .moveToTrash)
            let first = attempts.withLock {
                $0.append(url)
                return $0.count == 1
            }
            if first && resume.wait(timeout: .now() + 10) == .timedOut {
                Issue.record("Timed out waiting for the review to change")
            }
        }
        let app = try #require(model.selectedApp)
        model.includesApp = includeApp
        let files = model.selectedLeftovers.map(\.url)
        model.removeSelection()
        try await waitUntil { attempts.withLock { !$0.isEmpty } }
        model.setExclusions(ExclusionList([files[1].appending(path: "data"), files[2]]))
        model.setExclusions(ExclusionList([files[2]]))
        model.invalidate(RemovedPaths([files[3].appending(path: "data")]))
        resume.signal()
        try await waitUntil { !model.isRemoving }
        let expected = (includeApp ? [app.url] : []) + [files[0], files[4]]
        #expect(attempts.withLock { $0 } == expected)
        #expect(model.outcome?.removedApp == includeApp && model.outcome?.reviewChanged == true)
        #expect(model.outcome?.removedLeftovers == 2 && model.outcome?.failedCount == 3)
        #expect(model.failedLeftovers.isEmpty && model.leftoverSelection.isEmpty)
    }

    /// Hold the second validation check until Settings changes the exclusion list.
    @Test(.serialized, arguments: [SidebarItem.installers, .projects, .browserPrivacy])
    func exclusionDuringValidationStopsThePendingMove(_ page: SidebarItem) async throws {
        let home = try Fixture()
        let checks = OSAllocatedUnfairLock(initialState: 0)
        let resume = DispatchSemaphore(value: 0)
        defer { resume.signal() }
        let verify: @Sendable () -> Void = {
            let call = checks.withLock {
                $0 += 1
                return $0
            }
            if call == 2 && resume.wait(timeout: .now() + 10) == .timedOut {
                Issue.record("Timed out waiting for the new exclusion")
            }
        }
        let moved = OSAllocatedUnfairLock(initialState: [String]())
        let operation: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            moved.withLock { $0.append(url.lastPathComponent) }
        }
        if page == .browserPrivacy {
            let profile = "Library/Application Support/Google/Chrome/Default"
            for file in [
                "Preferences", "History", "Cookies", "IndexedDB/https_example.test_0.indexeddb.leveldb/CURRENT",
            ] {
                try home.file("\(profile)/\(file)")
            }
            let model = BrowserPrivacyModel(
                scanner: BrowserCacheScanner(home: home.url), locate: { $0 == .chrome ? home.url : nil },
                runningCheck: { _ in
                    verify(); return false
                }, operation: operation)
            model.scan(hasFullDiskAccess: false)
            try await waitUntil { model.phase == .results }
            let items = try #require(model.rows.first?.items)
            try #require(items.map(\.kind) == [.history, .cookies, .siteData])
            for item in items { model.toggle(item) }
            model.clean()
            try await waitUntil { checks.withLock { $0 == 2 } }
            model.setExclusions(
                ExclusionList([
                    items[0].url, items[2].url.appending(path: "https_example.test_0.indexeddb.leveldb/CURRENT"),
                ]))
            model.setExclusions(ExclusionList())
            resume.signal()
            try await waitUntil { model.phase == .results }
            #expect(moved.withLock { $0 } == ["Cookies"])
            #expect(model.lastCleanup?.trashedCount == 1 && model.lastCleanup?.failedCount == 2)
            #expect(model.selection.isEmpty && model.issues.isEmpty)
        } else if page == .installers {
            try home.file("Downloads/Archive.dmg", bytes: 65_536)
            try home.file("Downloads/Protected.pkg")
            try home.file("Downloads/Unchanged.pkg")
            let scanner = InstallerScanner(
                home: home.url,
                attachedImages: {
                    verify()
                    return []
                })
            let model = InstallerModel(scanner: scanner, operation: operation)
            model.setAge(.all)
            model.scan()
            try await waitUntil { model.phase == .results }
            let item = try #require(model.items.first)
            try #require(item.url.lastPathComponent == "Archive.dmg")
            for candidate in model.items { model.toggle(candidate) }
            model.clean()
            try await waitUntil { checks.withLock { $0 == 2 } }
            let queued = home.url.appending(path: "Downloads/Protected.pkg")
            model.setExclusions(ExclusionList([item.url, queued]))
            model.setExclusions(ExclusionList([item.url]))
            resume.signal()
            try await waitUntil { model.phase == .results }
            #expect(moved.withLock { $0 } == ["Unchanged.pkg"])
            #expect(model.lastCleanup?.trashedCount == 1 && model.lastCleanup?.failedCount == 2)
        } else {
            try home.file("site/package.json")
            try home.file("site/.next/build-manifest.json")
            try home.file("site/.next/cache/output")
            let later = Date(timeIntervalSinceNow: 8 * 86_400)
            let scanner = ProjectScanner(
                home: home.url,
                now: {
                    verify()
                    return later
                })
            let model = ProjectCleanerModel(scanner: scanner, operation: operation)
            model.scan(in: home.url.appending(path: "site"))
            try await waitUntil { model.phase == .results }
            let item = try #require(model.items.first)
            model.toggle(item)
            model.clean()
            try await waitUntil { checks.withLock { $0 == 2 } }
            model.setExclusions(ExclusionList([item.url.appending(path: "output")]))
            resume.signal()
            try await waitUntil { model.phase == .results }
            #expect(model.removals == 0 && model.lastCleanup?.failedCount == 1)
            #expect(moved.withLock { $0.isEmpty })
        }
    }
}
