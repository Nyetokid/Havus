import Foundation
import Testing
import os

@testable import HavusCore

struct ReviewProgressTests {
    @Test func duplicateCountingCoversPrefixMismatchesAndFullHashes() throws {
        let home = try TemporaryHome()
        let folder = try home.makeFolder("Docs")
        try home.makeFile("Docs/a", bytes: 100_000)
        try home.makeFile("Docs/b", bytes: 100_000)
        try Data(repeating: 4, count: 100_000).write(to: folder.appending(path: "c"))
        try home.makeFile("Docs/unique", bytes: 12)
        let updates = OSAllocatedUnfairLock(initialState: [ScanUpdate]())
        let result = DuplicateScanner(home: home.url).scan(in: [folder]) { value in
            updates.withLock { $0.append(value) }
        }
        #expect(result.groups.count == 1)
        let events = updates.withLock { $0 }
        #expect(events.first == .discovering(0))
        #expect(events.contains(.comparing(checked: 0, total: 3)))
        #expect(events.last == .comparing(checked: 3, total: 3))
    }

    @Test func projectScanSeparatesDiscoveryFromMeasurement() throws {
        let home = try TemporaryHome()
        let root = try home.makeFolder("Projects")
        try home.makeFile("Projects/web/package.json")
        try home.makeFile("Projects/web/.next/build-manifest.json")
        try home.makeFile("Projects/web/.next/cache/chunk")
        let updates = OSAllocatedUnfairLock(initialState: [ScanUpdate]())
        let result = ProjectScanner(home: home.url).scan(in: root) { value in
            updates.withLock { $0.append(value) }
        }
        #expect(result.items.count == 1)
        let events = updates.withLock { $0 }
        #expect(events.first == .discovering(1))
        #expect(events.last == .measuring(2))
    }
}
