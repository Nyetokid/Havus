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

    /// Hold the second attachment check or project clock read until Settings changes the exclusion list.
    @Test(.serialized, arguments: [SidebarItem.installers, .projects])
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
        if page == .installers {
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
