import Foundation
import Testing

@testable import Havus

@MainActor
struct CleanupHistoryTests {
    @Test func optInIsLocalAndClearingIsIndependentOfRecording() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        let mixed = CleanupSummary(
            trashedCount: 2, deletedCount: 1, trashedBytes: 4096, deletedBytes: 0, failedCount: 1)
        let beforeOptIn = history.recorder(for: .systemJunk)
        #expect(!history.enabled && history.entries.isEmpty)
        history.enabled = true
        beforeOptIn?(mixed)
        history.recorder(for: .systemJunk)?(CleanupSummary())
        #expect(history.entries.isEmpty)
        history.recorder(for: .systemJunk)?(mixed)
        let restored = CleanupHistory(defaults: defaults)
        #expect(restored.enabled)
        #expect(restored.entries == history.entries)
        #expect(restored.entries.first?.summary == mixed)
        restored.enabled = false
        restored.recorder(for: .browserPrivacy)?(mixed)
        #expect(restored.entries.count == 1)
        restored.clear()
        let reopened = CleanupHistory(defaults: defaults)
        #expect(!reopened.enabled && reopened.entries.isEmpty)
    }

    @Test func clearingOrPausingRevokesPendingRecordings() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        let summary = CleanupSummary(trashedCount: 1, trashedBytes: 8192)
        let pending = try #require(history.recorder(for: .largeFiles))
        history.enabled = false
        history.enabled = true
        pending(summary)
        #expect(history.entries.isEmpty)

        let beforeClear = try #require(history.recorder(for: .uninstaller))
        history.recorder(for: .startupItems)?(summary)
        history.clear()
        beforeClear(summary)
        #expect(history.entries.isEmpty)
        #expect(CleanupHistory(defaults: defaults).entries.isEmpty)
        history.recorder(for: .browserPrivacy)?(summary)
        #expect(history.entries.map(\.source) == [.browserPrivacy])
    }

    @Test func persistedDataContainsOnlySummaryFields() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        history.recorder(for: .browserPrivacy)?(CleanupSummary(trashedCount: 1, trashedBytes: 4096))
        let data = try #require(defaults.data(forKey: "CleanupHistory.entries.v1"))
        let entries = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let entry = try #require(entries.first)
        #expect(Set(entry.keys) == ["id", "date", "source", "summary"])
        let fields = try #require(entry["summary"] as? [String: NSNumber])
        #expect(
            Set(fields.keys) == [
                "trashedCount", "deletedCount", "trashedBytes", "deletedBytes", "failedCount", "trashNeedsPermission",
            ])
        history.clear()
        #expect(defaults.data(forKey: "CleanupHistory.entries.v1") == nil)
    }

    @Test func keepsRecentFailuresAndCapsStorage() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = CleanupHistory(defaults: defaults)
        history.enabled = true
        for count in 1...CleanupHistory.limit {
            history.recorder(for: .largeFiles)?(CleanupSummary(failedCount: count))
        }
        history.recorder(for: .systemJunk)?(CleanupSummary(trashNeedsPermission: true))
        let restored = CleanupHistory(defaults: defaults)
        #expect(restored.entries.count == CleanupHistory.limit)
        #expect(restored.entries.first?.summary.trashNeedsPermission == true)
        #expect(restored.entries.last?.summary.failedCount == 2)
        restored.clear()
        #expect(restored.enabled)
        #expect(CleanupHistory(defaults: defaults).entries.isEmpty)
    }
}
