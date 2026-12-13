import Foundation
import HavusCore
import Testing
import os

@testable import Havus

extension CleanupStateTests {
    /// Hold the second attachment check or project clock read until Settings changes the exclusion list.
    @Test(arguments: [SidebarItem.installers, .projects])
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
