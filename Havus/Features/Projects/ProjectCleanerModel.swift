import Foundation
import HavusCore
import Observation
import os

@MainActor
@Observable
final class ProjectCleanerModel: ReviewOwner {
    let reviewLink = ReviewLink()
    let tracker = ScanTracker()
    private(set) var issues: [URL: ReviewedMove] = [:]

    func retry(_ url: URL) {
        guard issues[url]?.canRetry == true, !selection.contains(url), let item = items.first(where: { $0.id == url })
        else { return }
        toggle(item)
    }

    func invalidate(_ paths: RemovedPaths) {
        if let pendingMove, paths.overlaps(pendingMove.url) { pendingMove.task.cancel() }
        issues = issues.filter { !paths.overlaps($0.key) }
        items.removeAll { paths.covers($0.url) }
        for item in items where paths.overlaps(item.url) { skipped.insert(item.id) }
        selection.formIntersection(items.filter(isSelectable).map(\.id))
    }

    enum Phase { case idle, scanning, results, cleaning }

    struct Group: Identifiable {
        let id: URL
        let items: [ProjectScanner.Item]
        let bytes: Int64
    }

    private(set) var phase: Phase = .idle
    private(set) var root: URL?
    private(set) var items: [ProjectScanner.Item] = []
    private(set) var selection: Set<URL> = []
    private(set) var skipped: Set<URL> = []
    private(set) var incomplete = false
    private(set) var lastCleanup: CleanupSummary?
    private(set) var removals = 0
    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingMove: (url: URL, task: Task<ReviewedMove, Never>)?
    @ObservationIgnored private var exclusions = ExclusionList()
    private let scanner: ProjectScanner
    private let operation: FileRemover.Operation

    init(
        scanner: ProjectScanner = ProjectScanner(),
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.scanner = scanner
        self.operation = operation
    }

    var groups: [Group] {
        Dictionary(grouping: items, by: \.project).map { project, items in
            Group(id: project, items: items, bytes: items.reduce(0) { $0 + $1.size })
        }.sorted { $0.bytes == $1.bytes ? $0.id.path < $1.id.path : $0.bytes > $1.bytes }
    }

    var availableSize: Int64 { items.reduce(0) { isSelectable($1) ? $0 + $1.size : $0 } }
    var selected: [ProjectScanner.Item] { items.filter { selection.contains($0.id) && isSelectable($0) } }
    var selectedSize: Int64 { selected.reduce(0) { $0 + $1.size } }

    func isSelectable(_ item: ProjectScanner.Item) -> Bool {
        !item.isRecent && !skipped.contains(item.id)
    }

    func toggle(_ item: ProjectScanner.Item) {
        guard phase == .results, isSelectable(item), items.contains(item) else { return }
        if !selection.insert(item.id).inserted { selection.remove(item.id) }
    }

    func clearSelection() { selection = [] }

    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        if let pendingMove, list.blocks(pendingMove.url) { pendingMove.task.cancel() }
        issues = issues.filter { !list.blocks($0.key) }
        items.removeAll { list.blocks($0.url) }
        selection.formIntersection(items.map(\.id))
    }

    func scan(in folder: URL) {
        guard phase == .idle || phase == .results else { return }
        let scanner = self.scanner
        let list = exclusions
        phase = .scanning
        reviewLink.beginScan()
        let progress = tracker.start()
        task = Task {
            let result = await Background.run { scanner.scan(in: folder, excluding: list, progress: progress) }
            guard !Task.isCancelled else { return }
            tracker.finish()
            issues = [:]
            root = folder
            items = result.items
            if list != exclusions { items.removeAll { exclusions.blocks($0.url) } }
            incomplete = result.incomplete
            lastCleanup = nil
            skipped = []
            reviewLink.finishScan()
            selection = []
            phase = .results
            Log.scan.notice("Project artifacts: \(self.items.count) candidates, incomplete: \(self.incomplete)")
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        task?.cancel()
        reviewLink.cancelScan()
        tracker.finish()
        phase = root == nil ? .idle : .results
    }

    func clean() {
        let targets = selected
        guard phase == .results, !targets.isEmpty else { return }
        let record = history?.recorder(for: .projects)
        let scanner = self.scanner
        let operation = self.operation
        phase = .cleaning
        task = Task {
            var summary = CleanupSummary()
            var moved: Set<URL> = []
            for item in targets {
                // A protected descendant also revokes consent for its enclosing artifact.
                guard selection.contains(item.id) else {
                    summary.failedCount += 1
                    continue
                }
                let list = exclusions
                let check = Task.detached(priority: .userInitiated) {
                    scanner.moveResult(item, excluding: list, operation: operation)
                }
                pendingMove = (item.url, check)
                let outcome = await check.value
                pendingMove = nil
                if outcome == .moved {
                    issues.removeValue(forKey: item.id)
                    moved.insert(item.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += item.size
                } else {
                    if selection.contains(item.id) { issues[item.id] = outcome }
                    if !outcome.canRetry { skipped.insert(item.id) }
                    summary.failedCount += 1
                }
            }
            items.removeAll { moved.contains($0.id) }
            if !moved.isEmpty {
                reviewLink.publish(moved)
                removals += 1
            }
            lastCleanup = summary
            selection = []
            record?(summary)
            phase = .results
            Log.removal.notice(
                "Project artifacts: \(summary.trashedCount) to the Trash, \(summary.failedCount) skipped")
        }
    }
}
