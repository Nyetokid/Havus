import Foundation
import Observation

/// An opt-in, bounded list of completed operations. Never persist scan results, file paths or app names.
@MainActor
@Observable
final class CleanupHistory {
    struct Entry: Codable, Identifiable, Equatable {
        let id: UUID
        let date: Date
        let source: SidebarItem
        let summary: CleanupSummary
    }

    private enum Key {
        static let enabled = "CleanupHistory.enabled"
        static let entries = "CleanupHistory.entries.v1"
    }

    private let defaults: UserDefaults
    @ObservationIgnored private var generation = 0
    static let limit = 50
    private(set) var entries: [Entry]
    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            generation += 1
            defaults.set(enabled, forKey: Key.enabled)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Key.enabled)
        let saved = defaults.data(forKey: Key.entries).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
        entries = Array((saved ?? []).prefix(Self.limit))
    }

    /// Capture consent before starting the work. Clearing or switching off invalidates pending recordings,
    /// even if recording is switched back on before the cleanup finishes.
    func recorder(for source: SidebarItem) -> (@MainActor (CleanupSummary) -> Void)? {
        guard enabled else { return nil }
        return { [weak self, generation] summary in
            guard let self, self.generation == generation else { return }
            self.append(source, summary)
        }
    }

    private func append(_ source: SidebarItem, _ summary: CleanupSummary) {
        guard
            summary.trashedCount > 0 || summary.deletedCount > 0 || summary.failedCount > 0
                || summary.trashNeedsPermission
        else { return }
        entries.insert(Entry(id: UUID(), date: .now, source: source, summary: summary), at: 0)
        if entries.count > Self.limit { entries.removeLast() }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Key.entries) }
    }

    func clear() {
        generation += 1
        entries = []
        defaults.removeObject(forKey: Key.entries)
    }
}
