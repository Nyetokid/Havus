import AppKit
import HavusCore
import Observation
import os

/// State for one junk page ("Sampah Sistem" or "Sampah Developer").
@MainActor
@Observable
final class JunkCleanerModel {
    enum Phase: Equatable {
        case idle
        case scanning(finished: Int, total: Int)
        case results
        case cleaning
    }

    let group: JunkRule.Group
    private(set) var phase: Phase = .idle
    private(set) var results: [JunkScanResult] = []
    var selection: Set<JunkItem.ID> = []
    var lastCleanup: CleanupSummary?
    var expanded: Set<JunkRule.ID> = []
    var topRow: URL?
    /// Goes up after each cleanup that removed something, so Peta Disk can tell when its map is older.
    private(set) var removals = 0

    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private let scanner: JunkScanner
    @ObservationIgnored private let operation: FileRemover.Operation
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var exclusions = ExclusionList()

    init(
        group: JunkRule.Group, scanner: JunkScanner = JunkScanner(),
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.group = group
        self.scanner = scanner
        self.operation = operation
    }

    private var rules: [JunkRule] { scanner.rules.filter { $0.group == group } }

    /// Results worth showing: something to clean, or a location macOS kept us out of.
    var visibleResults: [JunkScanResult] {
        results.filter { !$0.items.isEmpty || !$0.isComplete }
    }

    var hasItems: Bool { results.contains { !$0.items.isEmpty } }
    var isIncomplete: Bool { results.contains { !$0.isComplete } }

    var totalSize: Int64 { results.reduce(0) { $0 + $1.totalSize } }
    var selectedItems: [JunkItem] {
        let selected = selection
        return results.flatMap { $0.items.filter { selected.contains($0.id) } }
    }

    struct Review: Equatable {
        var count = 0
        var permanentCount = 0
        var bytes: Int64 = 0

        var onlyPermanent: Bool { count > 0 && count == permanentCount }
    }

    /// Count the same top-level targets as the cleanup report, not the checkboxes. A single Trash row can
    /// represent many items. Compute all three numbers together without building a list of selected items.
    var review: Review {
        let selected = selection
        var summary = Review()
        guard !selected.isEmpty else { return summary }
        for result in results {
            for item in result.items where selected.contains(item.id) {
                let count = item.removalTargets.count
                summary.count += count
                if result.rule.removal == .deletePermanently { summary.permanentCount += count }
                summary.bytes += item.size
            }
        }
        return summary
    }

    /// Sidebar badge after a scan, e.g. "3,2 GB".
    var badge: String? {
        guard phase == .results, totalSize > 0 else { return nil }
        return Format.bytes(totalSize)
    }

    /// Scanning or cleaning up, so a new scan has to wait.
    var isBusy: Bool {
        switch phase {
        case .scanning, .cleaning: true
        case .idle, .results: false
        }
    }

    func selectionState(of result: JunkScanResult) -> CheckState {
        let selected = selection
        guard let first = result.items.first, !selected.isEmpty else { return .off }
        let isOn = selected.contains(first.id)
        for item in result.items.dropFirst() where selected.contains(item.id) != isOn { return .mixed }
        return isOn ? .on : .off
    }

    func toggle(_ item: JunkItem) {
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
    }

    func toggleAll(in result: JunkScanResult) {
        let ids = Set(result.items.map(\.id))
        if ids.isSubset(of: selection) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    /// Scans and removals use `list` from now on, and results it blocks go away right away.
    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        results = results.map { $0.excluding(list) }
        selection.formIntersection(results.flatMap(\.items).map(\.id))
    }

    // MARK: - Scanning

    func scan() {
        guard !isBusy else { return }
        let rules = self.rules
        let scanner = self.scanner
        let exclusions = self.exclusions
        let runningApps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        phase = .scanning(finished: 0, total: rules.count)
        let start = Date.now

        task = Task {
            // Publish atomically so cancelling a rescan restores the user's previous review.
            var found: [JunkScanResult] = []
            await withTaskGroup(of: JunkScanResult.self) { group in
                for rule in rules {
                    group.addTask { scanner.scan(rule, inUseNames: runningApps, excluding: exclusions) }
                }
                for await scanned in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    found.append(scanned)
                    phase = .scanning(finished: found.count, total: rules.count)
                }
            }
            guard !Task.isCancelled else { return }
            if self.exclusions != exclusions { found = found.map { $0.excluding(self.exclusions) } }
            results = found.sorted { $0.totalSize > $1.totalSize }
            selection = Set(
                results.filter { $0.rule.safety == .safe && ($0.isComplete || $0.rule.strategy == .eachChild) }
                    .flatMap(\.items).filter { !$0.isInUse }.map(\.id))
            lastCleanup = nil
            phase = .results
            logScan(since: start)
        }
    }

    private func logScan(since start: Date) {
        let itemCount = results.reduce(0) { $0 + $1.items.count }
        let unreadable = results.filter { !$0.isComplete }.map(\.rule.id.rawValue)
        Log.scan.notice(
            "\(self.group.rawValue, privacy: .public) junk: \(itemCount) items, \(Log.megabytes(self.totalSize), format: .fixed(precision: 1)) MB, from \(self.results.count) rules in \(Date.now.timeIntervalSince(start), format: .fixed(precision: 1)) s. No permission for: \(unreadable.isEmpty ? "none" : unreadable.joined(separator: ", "), privacy: .public)"
        )
    }

    func cancel() {
        guard case .scanning = phase else { return }
        task?.cancel()
        task = nil
        phase = results.isEmpty ? .idle : .results
    }

    // MARK: - Cleaning

    func clean() {
        let items = selectedItems
        guard phase == .results, !items.isEmpty else { return }
        let rules = Dictionary(uniqueKeysWithValues: scanner.rules.map { ($0.id, $0) })
        let home = scanner.home
        let operation = self.operation
        let exclusions = self.exclusions
        let record = history?.recorder(for: group == .system ? .systemJunk : .developerJunk)
        phase = .cleaning

        task = Task {
            let (summary, removed) = await Background.run {
                JunkCleanerModel.remove(items, rules: rules, home: home, exclusions: exclusions, operation: operation)
            }
            Log.removal.notice(
                "\(self.group.rawValue, privacy: .public) junk: cleaned \(items.count) items, \(Log.megabytes(summary.trashedBytes), format: .fixed(precision: 1)) MB to the Trash, \(Log.megabytes(summary.deletedBytes), format: .fixed(precision: 1)) MB deleted, \(summary.failedCount) removals failed"
            )
            record?(summary)
            if !removed.isEmpty { removals += 1 }
            results = results.map { $0.removing(removed) }
            selection = []
            lastCleanup = summary
            phase = .results
        }
    }

    func emptyTrash() {
        guard phase == .results, let rule = scanner.rules.first(where: { $0.id == .trash }) else { return }
        let scanner = self.scanner
        let operation = self.operation
        let exclusions = self.exclusions
        let record = history?.recorder(for: .systemJunk)
        phase = .cleaning

        task = Task {
            let (summary, trash) = await Background.run {
                let result = scanner.scan(rule, excluding: exclusions)
                guard result.isComplete else {
                    return (CleanupSummary(trashNeedsPermission: true), result)
                }
                let (summary, removed) = JunkCleanerModel.remove(
                    result.items, rules: [rule.id: rule], home: scanner.home, exclusions: exclusions,
                    operation: operation)
                return (summary, result.removing(removed))
            }
            if summary.trashNeedsPermission {
                Log.removal.notice("Couldn't empty the Trash: it needs Full Disk Access")
            } else {
                Log.removal.notice(
                    "Emptied the Trash: \(Log.megabytes(summary.deletedBytes), format: .fixed(precision: 1)) MB deleted, \(summary.failedCount) removals failed"
                )
            }
            record?(summary)
            if summary.deletedCount > 0 {
                removals += 1
            }
            if let index = results.firstIndex(where: { $0.id == .trash }) {
                results[index] = trash.excluding(self.exclusions)
                selection.remove(rule.location(in: scanner.home))
            }
            lastCleanup = summary
            phase = .results
        }
    }

    /// Runs off the main actor. Every removal goes through `FileRemover`, which checks `PathGuard`.
    nonisolated private static func remove(
        _ items: [JunkItem], rules: [JunkRule.ID: JunkRule], home: URL, exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation
    ) -> (CleanupSummary, Set<URL>) {
        var removed: Set<URL> = []
        let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
        var summary = CleanupSummary()
        for item in items {
            guard let rule = rules[item.ruleID] else { continue }
            let report = remover.remove(
                item.removalTargets, method: rule.removal, allowedRoots: [rule.location(in: home)])
            removed.formUnion(report.removed)
            summary.failedCount += report.failures.count
            // One item can stand for many files, such as the Trash's. Those that went count even when others didn't.
            let bytes = item.size(of: report.removed)
            switch rule.removal {
            case .moveToTrash:
                summary.trashedCount += report.removed.count
                summary.trashedBytes += bytes
            case .deletePermanently:
                summary.deletedCount += report.removed.count
                summary.deletedBytes += bytes
            }
        }
        return (summary, removed)
    }
}
