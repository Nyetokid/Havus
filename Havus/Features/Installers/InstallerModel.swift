import Foundation
import HavusCore
import Observation
import os

@MainActor
@Observable
final class InstallerModel {
    enum Phase { case idle, scanning, results, cleaning }
    enum Age: Int, CaseIterable { case all = 0, week = 7, month = 30, quarter = 90 }

    private(set) var phase: Phase = .idle
    private(set) var age: Age = .month
    private(set) var items: [InstallerScanner.Item] = []
    private(set) var selection: Set<URL> = []
    private(set) var skipped: Set<URL> = []
    private(set) var incomplete = false
    private(set) var removals = 0
    var lastCleanup: CleanupSummary?
    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var exclusions = ExclusionList()
    private let scanner: InstallerScanner
    private let operation: FileRemover.Operation
    private var scannedAt: Date?

    init(
        scanner: InstallerScanner = InstallerScanner(),
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.scanner = scanner
        self.operation = operation
    }

    var visible: [InstallerScanner.Item] {
        guard age != .all, let scannedAt else { return items }
        let cutoff = scannedAt.addingTimeInterval(-Double(age.rawValue) * 86_400)
        return items.filter { $0.lastChange <= cutoff }
    }

    func isSelectable(_ item: InstallerScanner.Item) -> Bool {
        item.availability == .available && !skipped.contains(item.id)
    }

    var availableSize: Int64 {
        visible.reduce(0) { isSelectable($1) ? $0 + $1.size : $0 }
    }

    var selected: [InstallerScanner.Item] {
        let ids = selection
        return visible.filter { ids.contains($0.id) && isSelectable($0) }
    }

    var selectedSize: Int64 { selected.reduce(0) { $0 + $1.size } }

    func setAge(_ age: Age) {
        guard phase != .cleaning, phase != .scanning else { return }
        self.age = age
        selection.formIntersection(visible.map(\.id))
    }

    func toggle(_ item: InstallerScanner.Item) {
        guard phase == .results, isSelectable(item), visible.contains(item) else { return }
        if !selection.insert(item.id).inserted { selection.remove(item.id) }
    }

    func clearSelection() { selection = [] }

    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        items.removeAll { list.blocks($0.url) }
        selection.formIntersection(items.map(\.id))
    }

    func scan(at date: Date = .now) {
        guard phase == .idle || phase == .results else { return }
        phase = .scanning
        let scanner = self.scanner
        let list = exclusions
        task = Task {
            let result = await Background.run { scanner.scan(excluding: list) }
            guard !Task.isCancelled else { return }
            items = result.items
            if list != exclusions { items.removeAll { exclusions.blocks($0.url) } }
            incomplete = result.incomplete
            scannedAt = date
            lastCleanup = nil
            skipped = []
            selection = []
            phase = .results
            Log.scan.notice("Installers: \(self.items.count) candidates, incomplete: \(self.incomplete)")
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        task?.cancel()
        phase = scannedAt == nil ? .idle : .results
    }

    func clean() {
        let targets = selected
        guard phase == .results, !targets.isEmpty else { return }
        let record = history?.recorder(for: .installers)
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
                    // A changed file or newly attached image needs a fresh review, not a retry on stale metadata.
                    skipped.insert(item.id)
                    summary.failedCount += 1
                }
            }
            items.removeAll { moved.contains($0.id) }
            if !moved.isEmpty { removals += 1 }
            selection = []
            lastCleanup = summary
            record?(summary)
            phase = .results
            Log.removal.notice("Installers: \(summary.trashedCount) to the Trash, \(summary.failedCount) skipped")
        }
    }
}
