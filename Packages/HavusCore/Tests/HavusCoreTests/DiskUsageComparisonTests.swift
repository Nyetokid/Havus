import Foundation
import Testing

@testable import HavusCore

struct DiskUsageComparisonTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    private func file(_ name: String, _ bytes: Int64, complete: Bool = true) -> DiskUsageItem {
        DiskUsageItem(
            url: home.appending(path: name, directoryHint: .notDirectory), kind: .file, bytes: bytes,
            isComplete: complete, children: nil, otherItems: .none)
    }

    private func folder(_ name: String, _ bytes: Int64, children: [DiskUsageItem]?) -> DiskUsageItem {
        DiskUsageItem(
            url: home.appending(path: name, directoryHint: .isDirectory), kind: .folder, bytes: bytes,
            isComplete: true, children: children, otherItems: .none)
    }

    private func map(
        _ time: TimeInterval, _ children: [DiskUsageItem], other: Int64 = 0, access: Bool = true
    ) -> DiskUsageSnapshot {
        let root = DiskUsageItem(
            url: home, kind: .folder, bytes: children.reduce(other) { $0 + $1.bytes },
            isComplete: children.allSatisfy(\.isComplete), children: children,
            otherItems: .init(count: other == 0 ? 0 : 1, bytes: other))
        return DiskUsageSnapshot(root: root, date: Date(timeIntervalSince1970: time), hadFullDiskAccess: access)
    }

    @Test func comparesOneFolderAtATimeAndSortsByMagnitude() throws {
        let old = map(1, [file("same", 1), file("gone", 90), file("grew", 20), file("shrank", 15)])
        let new = map(2, [file("same", 1), file("new", 10), file("grew", 60), file("shrank", 12)])
        let report = try #require(DiskUsageComparison(from: old, to: new, path: [home]))
        #expect(!report.isPartial && report.delta == -43)
        #expect(report.changes.map(\.id) == ["gone", "grew", "new", "shrank"])
        #expect(report.changes.map(\.delta) == [-90, 40, 10, -3])
        #expect(report.changes.first?.after == nil && report.changes[2].before == nil)
    }

    @Test func unchangedFoldersRemainBrowsableWhenChangesCancelOut() throws {
        let first = folder("work", 100, children: [file("work/a", 10), file("work/b", 90)])
        let last = folder("work", 100, children: [file("work/a", 40), file("work/b", 60)])
        let old = map(1, [first])
        let new = map(2, [last])
        let top = try #require(DiskUsageComparison(from: old, to: new, path: [home]))
        #expect(top.changes.isEmpty && top.otherFolders.map(\.id) == [last.id])
        let nested = try #require(DiskUsageComparison(from: old, to: new, path: [home, last.id]))
        #expect(nested.delta == 0 && nested.changes.map(\.delta) == [30, -30])
    }

    @Test func topListTurnoverDoesNotImplyCreationOrRemoval() throws {
        let old = map(1, [file("both", 100), file("dropped", 20)], other: 10)
        let new = map(2, [file("both", 90), file("entered", 70)], other: 15)
        let report = try #require(DiskUsageComparison(from: old, to: new, path: [home]))
        #expect(report.isPartial && report.delta == 45)
        #expect(report.changes.map(\.id) == ["both"])
        #expect(report.changes.first?.delta == -10)
    }

    @Test func unreadableItemsDoNotHideReliableSiblingsOrInventTotals() throws {
        let old = map(1, [file("work", 100), file("locked", 120), file("missing", 40)])
        let new = map(2, [file("work", 130), file("locked", 0, complete: false)])
        let report = try #require(DiskUsageComparison(from: old, to: new, path: [home]))
        #expect(report.isPartial && report.delta == nil)
        #expect(report.changes.map(\.id) == ["work"])
        #expect(report.changes.first?.delta == 30)
    }

    @Test func missingDetailsAreNotAnEmptyFolder() throws {
        let small = folder("work", 10, children: nil)
        let large = folder("work", 120, children: [file("work/data", 120)])
        let old = map(1, [small])
        let new = map(2, [large])
        let report = try #require(DiskUsageComparison(from: old, to: new, path: [home, large.id]))
        #expect(report.delta == 110 && report.isPartial && report.changes.isEmpty)
        let changedType = map(3, [file("work", 90)])
        let replaced = try #require(DiskUsageComparison(from: new, to: changedType, path: [home]))
        #expect(replaced.changes.isEmpty && replaced.isPartial)
        #expect(DiskUsageComparison(from: new, to: changedType, path: [home, large.id]) == nil)
    }

    @Test func rejectsDifferentScopesAndNonChronologicalScans() {
        let old = map(1, [])
        let new = map(2, [])
        #expect(DiskUsageComparison(from: old, to: map(2, [], access: false), path: [home]) == nil)
        #expect(DiskUsageComparison(from: old, to: new, path: [home.deletingLastPathComponent()]) == nil)
        #expect(DiskUsageComparison(from: new, to: old, path: [home]) == nil)
        #expect(DiskUsageComparison(from: old, to: old, path: [home]) == nil)
    }

    @Test func storesOnlyAnExplicitCompatibleBaselineAndClearsItOnNextSingleSave() throws {
        let storage = try TemporaryHome()
        let url = storage.url.appending(path: "DiskMap.plist")
        let old = map(1, [file("first", 30)])
        let new = map(2, [file("first", 10)])
        try new.save(to: url, previous: old)
        let loaded = try #require(DiskUsageSnapshot.loadMaps(from: url, of: home))
        let previous = try #require(loaded.previous)
        #expect(DiskUsageComparison(from: previous, to: loaded.latest, path: [home])?.delta == -20)
        try new.save(to: url)
        #expect(DiskUsageSnapshot.loadMaps(from: url, of: home)?.previous == nil)
        try new.save(to: url, previous: map(1, [], access: false))
        #expect(DiskUsageSnapshot.loadMaps(from: url, of: home)?.previous == nil)
        #expect(DiskUsageSnapshot.load(from: url, of: home)?.date == new.date)
    }
}
