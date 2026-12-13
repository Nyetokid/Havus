import Foundation
import HavusCore
import Observation
import os

@MainActor
@Observable
final class DuplicateFilesModel {
    enum Phase { case idle, scanning, results, cleaning }

    private(set) var phase: Phase = .idle
    private(set) var roots: [URL] = []
    private(set) var groups: [DuplicateScanner.Group] = []
    private(set) var selection: Set<URL> = []
    private(set) var selectedSize: Int64 = 0
    private(set) var incomplete = false
    private(set) var lastCleanup: CleanupSummary?
    private(set) var removals = 0
    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private var exclusions = ExclusionList()
    @ObservationIgnored private var task: Task<Void, Never>?
    private let scanner: DuplicateScanner
    private let operation: FileRemover.Operation

    init(
        scanner: DuplicateScanner = DuplicateScanner(),
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.scanner = scanner
        self.operation = operation
    }

    var review: [DuplicateScanner.Move] {
        let selected = selection
        return groups.flatMap { $0.review(selected) }
    }

    func toggle(_ file: DuplicateScanner.File, in group: DuplicateScanner.Group) {
        guard phase == .results, let current = groups.first(where: { $0.id == group.id }),
            current.files.contains(file)
        else { return }
        if selection.contains(file.id) {
            selection.remove(file.id)
            selectedSize -= file.size
        } else if current.files.contains(where: { $0.id != file.id && !selection.contains($0.id) }) {
            selection.insert(file.id)
            selectedSize += file.size
        }
    }

    func clearSelection() {
        selection = []
        selectedSize = 0
    }

    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        if phase == .cleaning { task?.cancel() }
        // A protected file may have been the only copy the user intended to keep. Require fresh consent.
        clearSelection()
        groups = groups.compactMap { $0.retaining { !list.blocks($0.url) } }
    }

    func scan(in folders: [URL]) {
        guard !folders.isEmpty, phase == .idle || phase == .results else { return }
        phase = .scanning
        let scanner = self.scanner
        let list = exclusions
        task = Task {
            let result = await Background.run { scanner.scan(in: folders, excluding: list) }
            guard !Task.isCancelled else { return }
            roots = folders
            groups = result.groups
            if list != exclusions { groups = groups.compactMap { $0.retaining { !exclusions.blocks($0.url) } } }
            incomplete = result.incomplete
            lastCleanup = nil
            clearSelection()
            phase = .results
            Log.scan.notice("Duplicate files: \(self.groups.count) groups, incomplete: \(self.incomplete)")
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        task?.cancel()
        phase = roots.isEmpty ? .idle : .results
    }

    func clean() {
        guard phase == .results, !selection.isEmpty else { return }
        let moves = review
        guard moves.count == selection.count else { return }
        let record = history?.recorder(for: .duplicates)
        let scanner = self.scanner
        let operation = self.operation
        phase = .cleaning
        task = Task {
            var summary = CleanupSummary()
            var removed: Set<URL> = []
            var failed: Set<URL> = []
            for move in moves {
                if Task.isCancelled {
                    summary.failedCount += moves.count - removed.count - failed.count
                    break
                }
                let list = exclusions
                let moved = await Background.run {
                    scanner.moveToTrash(move, excluding: list, operation: operation)
                }
                if moved {
                    removed.insert(move.file.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += move.file.size
                } else {
                    failed.insert(move.file.id)
                    summary.failedCount += 1
                }
            }
            // A failed check can mean the retained copy changed. Don't offer that group until the next scan.
            groups = groups.compactMap { group in
                guard !group.files.contains(where: { failed.contains($0.id) }) else { return nil }
                return group.retaining { !removed.contains($0.id) }
            }
            if !removed.isEmpty { removals += 1 }
            clearSelection()
            lastCleanup = summary
            record?(summary)
            phase = .results
            Log.removal.notice("Duplicate files: \(summary.trashedCount) moved, \(summary.failedCount) skipped")
        }
    }
}
