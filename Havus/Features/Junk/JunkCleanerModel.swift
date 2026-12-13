import AppKit
import HavusCore
import Observation
import os

/// State for one junk page ("Sampah Sistem" or "Sampah Developer").
@MainActor
@Observable
final class JunkCleanerModel: ReviewOwner {
    let reviewLink = ReviewLink()
    private(set) var issues: [URL: ReviewedMove] = [:]

    var selectedFailureIDs: Set<URL> {
        guard !issues.isEmpty else { return [] }
        return Set(selectedItems.flatMap(\.removalTargets)).intersection(issues.keys)
    }

    func retry(_ url: URL) {
        guard phase == .results, issues[url]?.canRetry == true,
            let item = results.flatMap(\.items).first(where: { $0.removalTargets.contains(url) })
        else { return }
        selection.insert(item.id)
    }

    func invalidate(_ paths: RemovedPaths) {
        issues = issues.filter { !paths.overlaps($0.key) }
        let affected = results.flatMap(\.items).flatMap(\.removalTargets).filter(paths.overlaps)
        guard !affected.isEmpty else { return }
        let stale = Set(affected)
        for item in selectedItems where !stale.isDisjoint(with: item.removalTargets) { selection.remove(item.id) }
        results = results.map { $0.removing(stale) }
    }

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
    /// Adding an exclusion revokes consent for this batch, even if the user removes it again.
    @ObservationIgnored private var batchExclusions: OSAllocatedUnfairLock<[ExclusionList]>?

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

    /// Dismissing a summary must not hide unresolved failures, even when the last row is gone.
    var showsCleanState: Bool { lastCleanup == nil && issues.isEmpty && visibleResults.isEmpty }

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
        var permanentBytes: Int64 = 0
        var moveCount: Int { count - permanentCount }
        var moveBytes: Int64 { bytes - permanentBytes }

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
                if result.rule.removal == .deletePermanently {
                    summary.permanentCount += count
                    summary.permanentBytes += item.size
                }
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
        if !list.isEmpty { batchExclusions?.withLock { $0.append(list) } }
        exclusions = list
        issues = issues.filter { !list.blocks($0.key) }
        results = results.map { $0.excluding(list) }
        selection.formIntersection(results.flatMap(\.items).map(\.id))
    }

    // MARK: - Scanning

    func scan() {
        guard !isBusy else { return }
        reviewLink.beginScan()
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
            issues = [:]
            reviewLink.finishScan()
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
        reviewLink.cancelScan()
        phase = results.isEmpty ? .idle : .results
    }

    // MARK: - Cleaning

    /// The post-cleanup shortcut also appears on Developer Junk, which has no Trash row of its own.
    /// Read the Trash before confirmation, never afterwards. Cancelling the sheet cancels this scan.
    func scanTrashForReview() async -> JunkScanResult? {
        guard phase == .results, let rule = scanner.rules.first(where: { $0.id == .trash }) else { return nil }
        let scanner = self.scanner
        let list = exclusions
        let trash = await Background.run { scanner.scan(rule, excluding: list) }
        guard !Task.isCancelled, phase == .results, list == exclusions else { return nil }
        guard trash.isComplete, !trash.items.isEmpty else {
            if !trash.isComplete { Log.scan.notice("Couldn't read the entire Trash for review") }
            lastCleanup = CleanupSummary(trashNeedsPermission: !trash.isComplete)
            updateTrashRow(trash)
            return nil
        }
        return trash
    }

    private func updateTrashRow(_ trash: JunkScanResult) {
        if let index = results.firstIndex(where: { $0.id == .trash }) {
            results[index] = trash.excluding(exclusions)
            selection.remove(trash.rule.location(in: scanner.home))
        }
    }

    func emptyTrash(_ reviewed: JunkScanResult) {
        guard reviewed.id == .trash, reviewed.isComplete else { return }
        clean(reviewed.excluding(exclusions).items, reviewedTrash: reviewed)
    }

    /// Ordinary cleanup never empties the Trash, even for a mixed selection.
    func clean() {
        let movable = Set(rules.filter { $0.removal == .moveToTrash }.map(\.id))
        clean(selectedItems.filter { movable.contains($0.ruleID) })
    }

    func deleteSelectedTrash() {
        guard let trash = results.first(where: { $0.id == .trash && $0.rule.removal == .deletePermanently }),
            !trash.items.isEmpty, trash.items.allSatisfy({ selection.contains($0.id) })
        else { return }
        clean(trash.items, reviewedTrash: trash)
    }

    private func clean(_ items: [JunkItem], reviewedTrash: JunkScanResult? = nil) {
        guard phase == .results, !items.isEmpty else { return }
        let rules = Dictionary(uniqueKeysWithValues: scanner.rules.map { ($0.id, $0) })
        let home = scanner.home
        let changes = OSAllocatedUnfairLock(initialState: [ExclusionList]())
        batchExclusions = changes
        // Check each child after PathGuard and identity validation, including grouped Trash contents.
        // Copy the snapshots before resolving paths so Settings never waits on file-system work.
        let operation: FileRemover.Operation = { [operation = self.operation] url, method in
            let added = changes.withLock { $0 }
            guard !added.contains(where: { $0.blocks(url) }) else { throw CancellationError() }
            try operation(url, method)
        }
        let exclusions = self.exclusions
        let source = reviewedTrash == nil ? group : .system
        let record = history?.recorder(for: source == .system ? .systemJunk : .developerJunk)
        phase = .cleaning

        task = Task {
            let (summary, removed, failures) = await Background.run {
                JunkCleanerModel.remove(items, rules: rules, home: home, exclusions: exclusions, operation: operation)
            }
            Log.removal.notice(
                "\(source.rawValue, privacy: .public) junk: cleaned \(items.count) items, \(Log.megabytes(summary.trashedBytes), format: .fixed(precision: 1)) MB to the Trash, \(Log.megabytes(summary.deletedBytes), format: .fixed(precision: 1)) MB deleted, \(summary.failedCount) removals failed"
            )
            record?(summary)
            batchExclusions = nil
            let added = changes.withLock { $0 }
            // Retrying one item must not discard the recovery actions for unrelated failures.
            let pending = failures.filter { url, _ in !added.contains { $0.blocks(url) } }
            issues = issues.filter { !removed.contains($0.key) }.merging(pending) { _, latest in latest }
            if !removed.isEmpty {
                removals += 1
                reviewLink.publish(removed)
            }
            if let reviewedTrash {
                let remaining = reviewedTrash.removing(removed)
                updateTrashRow(added.reduce(remaining) { $0.excluding($1) })
            } else {
                results = results.map { $0.removing(removed) }
                selection = []
            }
            lastCleanup = summary
            phase = .results
        }
    }

    /// Runs off the main actor. Every removal goes through `FileRemover`, which checks `PathGuard`.
    nonisolated private static func remove(
        _ items: [JunkItem], rules: [JunkRule.ID: JunkRule], home: URL, exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation
    ) -> (CleanupSummary, Set<URL>, [URL: ReviewedMove]) {
        var removed: Set<URL> = []
        var failures: [URL: ReviewedMove] = [:]
        let guardrails = PathGuard(home: home, exclusions: exclusions)
        var summary = CleanupSummary()
        for item in items {
            guard let rule = rules[item.ruleID] else { continue }
            let remover = FileRemover(pathGuard: guardrails) { url, method in
                guard item.matchesReview(url) else { throw CocoaError(.fileReadCorruptFile) }
                try operation(url, method)
            }
            let report = remover.remove(
                item.removalTargets, method: rule.removal, allowedRoots: [rule.location(in: home)])
            removed.formUnion(report.removed)
            summary.failedCount += report.failures.count
            for failure in report.failures {
                if !item.matchesReview(failure.url) {
                    failures[failure.url] = .changed
                } else if item.ruleID == .trash || report.failures.count > 1 {
                    // Never select an entire failed batch or a permanent deletion as a single-item retry.
                    failures[failure.url] = .needsReview
                } else {
                    failures[failure.url] = ReviewedMove(report)
                }
            }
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
        return (summary, removed, failures)
    }
}
