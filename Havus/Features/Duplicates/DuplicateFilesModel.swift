import Foundation
import HavusCore
import Observation
import os

@MainActor
@Observable
final class DuplicateFilesModel: ReviewOwner {
    let reviewLink = ReviewLink()
    let tracker = ScanTracker()
    private(set) var issues: [URL: ReviewedMove] = [:]

    func retry(_ url: URL) {
        guard issues[url]?.canRetry == true, !selection.contains(url) else { return }
        for group in groups {
            if let file = group.files.first(where: { $0.id == url }) {
                toggle(file, in: group)
                return
            }
        }
    }

    func invalidate(_ paths: RemovedPaths) {
        issues = issues.filter { !paths.covers($0.key) }
        // Never silently change the copy the user expected to keep. Preserve unrelated groups.
        groups = groups.compactMap { group in
            guard group.files.contains(where: { paths.covers($0.url) }) else { return group }
            for file in group.files where selection.remove(file.id) != nil { selectedSize -= file.size }
            return group.retaining { !paths.covers($0.url) }
        }
    }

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

    /// Drop only components shared by the entire group. Keep the differing folders and the filename visible.
    static func labels(for urls: [URL]) -> [URL: String] {
        let paths = urls.map { $0.pathComponents }
        guard let first = paths.first, paths.count > 1 else { return [:] }
        let shortest = paths.map(\.count).min() ?? 0
        var start = 0
        while start < shortest - 1 && paths.allSatisfy({ $0[start] == first[start] }) { start += 1 }
        var end = 0
        while end < shortest - start && paths.allSatisfy({ $0[$0.count - 1 - end] == first[first.count - 1 - end] }) {
            end += 1
        }
        var labels: [URL: String] = [:]
        for (url, parts) in zip(urls, paths) {
            let differing = parts.dropFirst(start).dropLast(end).joined(separator: "/")
            let suffix = end > 1 ? "/…/" : "/"
            labels[url] =
                differing.isEmpty ? Format.path(url) : differing + (end > 0 ? suffix + url.lastPathComponent : "")
        }
        return labels
    }

    var reviewEntries: [SelectionReview.Entry] {
        let ids = selection
        return groups.flatMap { group -> [SelectionReview.Entry] in
            let moves = group.review(ids)
            guard !moves.isEmpty else { return [] }
            let names = Self.labels(for: group.files.map(\.url))
            return moves.map { move in
                let kept = names[move.kept.id] ?? Format.path(move.kept.url)
                return SelectionReview.Entry(
                    id: move.file.id, name: names[move.file.id] ?? Format.path(move.file.url),
                    detail: String(localized: "Tetap disimpan: \(kept)"), bytes: move.file.size, kept: move.kept.url)
            }
        }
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
        issues = issues.filter { !list.blocks($0.key) }
        if phase == .cleaning { task?.cancel() }
        // A protected file may have been the only copy the user intended to keep. Require fresh consent.
        clearSelection()
        groups = groups.compactMap { $0.retaining { !list.blocks($0.url) } }
    }

    func scan(in folders: [URL]) {
        guard !folders.isEmpty, phase == .idle || phase == .results else { return }
        phase = .scanning
        reviewLink.beginScan()
        let scanner = self.scanner
        let list = exclusions
        let progress = tracker.start()
        task = Task {
            let result = await Background.run { scanner.scan(in: folders, excluding: list, progress: progress) }
            guard !Task.isCancelled else { return }
            tracker.finish()
            issues = [:]
            roots = folders
            groups = result.groups
            if list != exclusions { groups = groups.compactMap { $0.retaining { !exclusions.blocks($0.url) } } }
            incomplete = result.incomplete
            lastCleanup = nil
            clearSelection()
            reviewLink.finishScan()
            phase = .results
            Log.scan.notice("Duplicate files: \(self.groups.count) groups, incomplete: \(self.incomplete)")
        }
    }

    func cancel() {
        guard phase == .scanning else { return }
        task?.cancel()
        reviewLink.cancelScan()
        tracker.finish()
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
                    summary.failedCount = moves.count - removed.count
                    break
                }
                guard selection.contains(move.file.id) else {
                    summary.failedCount += 1
                    continue
                }
                let list = exclusions
                let outcome = await Background.run {
                    scanner.moveResult(move, excluding: list, operation: operation)
                }
                if outcome == .moved {
                    issues.removeValue(forKey: move.file.id)
                    removed.insert(move.file.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += move.file.size
                } else {
                    if selection.contains(move.file.id) { issues[move.file.id] = outcome }
                    if !outcome.canRetry { failed.insert(move.file.id) }
                    summary.failedCount += 1
                }
            }
            // A failed check can mean the retained copy changed. Don't offer that group until the next scan.
            groups = groups.compactMap { group in
                guard !group.files.contains(where: { failed.contains($0.id) }) else { return nil }
                return group.retaining { !removed.contains($0.id) }
            }
            if !removed.isEmpty {
                reviewLink.publish(removed)
                removals += 1
            }
            clearSelection()
            lastCleanup = summary
            record?(summary)
            phase = .results
            Log.removal.notice("Duplicate files: \(summary.trashedCount) moved, \(summary.failedCount) skipped")
        }
    }
}
