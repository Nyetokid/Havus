import Foundation
import Testing

@testable import HavusCore

struct StorageInsightsTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let disk = DiskSpace(volumeName: "Test", totalBytes: 1_000, availableBytes: 300)

    private func folder(
        _ path: String, _ bytes: Int64, children: [DiskUsageItem]? = nil, complete: Bool = true
    ) -> DiskUsageItem {
        let remainder = bytes - (children ?? []).reduce(0) { $0 + $1.bytes }
        return DiskUsageItem(
            url: path.isEmpty ? home : home.appending(path: path, directoryHint: .isDirectory), kind: .folder,
            bytes: bytes, isComplete: complete, children: children,
            otherItems: children != nil && remainder > 0 ? .init(count: 3, bytes: remainder) : .none)
    }

    private func report(_ root: DiskUsageItem, disk: DiskSpace?) -> StorageInsights {
        StorageInsights(snapshot: DiskUsageSnapshot(root: root, date: .now, hadFullDiskAccess: true, disk: disk))
    }

    @Test func groupsKnownLocationsWithoutCountingAnyParentTwice() throws {
        let library = folder(
            "Library", 220,
            children: [
                folder("Library/Application Support", 100), folder("Library/Developer", 50),
                folder("Library/Caches", 40), folder("Library/Logs", 10),
            ])
        let root = folder(
            "", 500,
            children: [
                library, folder("Documents", 30, children: [folder("Documents/Caches", 30)]),
                folder("Applications", 20), folder("Downloads", 40), folder(".Trash", 10),
                folder(".cache", 90, children: [folder(".cache/huggingface", 70)]),
                folder(".ollama", 60, children: [folder(".ollama/models", 50)]), folder(".cargo", 20),
            ])
        let insights = report(root, disk: disk)
        let totals = Dictionary(uniqueKeysWithValues: insights.buckets.map { ($0.id, $0.bytes) })
        #expect(
            totals == [
                .appData: 100, .developer: 70, .caches: 70, .personal: 30, .applications: 20,
                .downloads: 40, .trash: 10, .models: 120, .other: 40,
            ])
        #expect(insights.buckets.first?.id == .models)
        #expect(insights.buckets.reduce(0) { $0 + $1.bytes } == insights.mappedBytes)
        #expect(insights.mappedBytes == 500 && insights.unmappedBytes == 200)
        let other = try #require(insights.buckets.first { $0.id == .other })
        #expect(other.sources.allSatisfy { $0.isRemainder && !$0.canExplore })
    }

    @Test func doesNotGuessAtHiddenDetailsOrUnreadableBytes() throws {
        let root = folder(
            "", 160, children: [folder("Library", 100), folder("Downloads", 40, complete: false)], complete: false)
        let insights = report(root, disk: disk)
        #expect(!insights.isComplete)
        #expect(insights.unmappedBytes == 540)
        #expect(insights.buckets.map(\.id) == [.other, .downloads])
        #expect(insights.buckets.map(\.bytes) == [120, 40])
        #expect(insights.buckets.flatMap(\.sources).allSatisfy { !$0.canExplore })
    }

    @Test func missingInvalidAndNonComparableReadingsNeverProduceFakeGaps() {
        let root = folder("", 740, children: [folder("Music", 740)])
        #expect(report(root, disk: disk).unmappedBytes == nil)
        #expect(report(root, disk: disk).disk == disk)
        for reading: DiskSpace? in [
            nil, DiskSpace(volumeName: "", totalBytes: 0, availableBytes: 0),
            DiskSpace(volumeName: "", totalBytes: 1_000, availableBytes: -1),
            DiskSpace(volumeName: "", totalBytes: 1_000, availableBytes: 1_001),
        ] {
            let insights = report(root, disk: reading)
            #expect(insights.disk == nil && insights.unmappedBytes == nil)
            #expect(insights.buckets.first?.bytes == 740)
        }
        #expect(report(folder("", 700), disk: disk).unmappedBytes == 0)
        #expect(report(folder("", 0), disk: disk).buckets.isEmpty)
    }

    @Test func persistsTheScanReadingAndStillLoadsOldMaps() throws {
        let storage = try TemporaryHome()
        let file = storage.url.appending(path: "Map.plist")
        let root = folder("", 100, children: [folder("Downloads", 100)])
        let earlier = DiskUsageSnapshot(root: root, date: .distantPast, hadFullDiskAccess: true)
        try earlier.save(to: file)
        let legacy = try #require(DiskUsageSnapshot.load(from: file, of: home))
        #expect(legacy.disk == nil && StorageInsights(snapshot: legacy).unmappedBytes == nil)
        try DiskUsageSnapshot(root: root, date: .now, hadFullDiskAccess: true, disk: disk)
            .save(to: file, previous: earlier)
        let maps = try #require(DiskUsageSnapshot.loadMaps(from: file, of: home))
        #expect(maps.latest.disk == disk && maps.previous?.date == earlier.date)
        #expect(StorageInsights(snapshot: maps.latest).unmappedBytes == 600)
    }
}
