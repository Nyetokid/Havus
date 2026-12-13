import Foundation
import HavusCore
import Observation
import os

@MainActor
@Observable
final class ProjectCleanerModel {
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
        items.removeAll { list.blocks($0.url) }
        selection.formIntersection(items.map(\.id))
    }

    func scan(in folder: URL) {
        guard phase == .idle || phase == .results else { return }
        let scanner = self.scanner
        let list = exclusions
        phase = .scanning
        task = Task {
            let result = await Background.run { scanner.scan(in: folder, excluding: list) }
            guard !Task.isCancelled else { return }
            root = folder
            items = result.items
            if list != exclusions { items.removeAll { exclusions.blocks($0.url) } }
            incomplete = result.incomplete
            lastCleanup = nil
            skipped = []
            selection = []
            phase = .results
            Log.scan.notice("Project artifacts: \(self.items.count) candidates, incomplete: \(self.incomplete)")
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        task?.cancel()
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
                let list = exclusions
                let success = await Background.run {
                    scanner.moveToTrash(item, excluding: list, operation: operation)
                }
                if success {
                    moved.insert(item.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += item.size
                } else {
                    skipped.insert(item.id)
                    summary.failedCount += 1
                }
            }
            items.removeAll { moved.contains($0.id) }
            if !moved.isEmpty { removals += 1 }
            lastCleanup = summary
            selection = []
            record?(summary)
            phase = .results
            Log.removal.notice(
                "Project artifacts: \(summary.trashedCount) to the Trash, \(summary.failedCount) skipped")
        }
    }
}
