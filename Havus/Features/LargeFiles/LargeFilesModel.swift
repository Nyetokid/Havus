import AppKit
import HavusCore
import Observation
import os

struct RemovalSummary: Equatable {
    let count: Int
    let bytes: Int64
    let failedCount: Int
}

@MainActor
@Observable
final class LargeFilesModel {
    enum Phase: Equatable {
        case idle, searching, results, removing
    }

    enum MinimumSize: Int64, CaseIterable, Identifiable {
        case mb50 = 50_000_000
        case mb100 = 100_000_000
        case mb500 = 500_000_000
        case gb1 = 1_000_000_000

        var id: Self { self }
        var label: String { Format.bytes(rawValue) }
    }

    enum LastOpened: Int, CaseIterable, Identifiable {
        case any = 0
        case threeMonths = 90
        case sixMonths = 180
        case oneYear = 365

        var id: Self { self }

        var cutoff: Date? {
            self == .any ? nil : Calendar.current.date(byAdding: .day, value: -rawValue, to: .now)
        }
    }

    struct Filters: Equatable {
        var minimumSize: MinimumSize = .mb100
        var lastOpened: LastOpened = .any
    }

    var filters = Filters()
    private(set) var appliedFilters: Filters?
    var topFile: LargeFile.ID?
    /// Keyboard navigation and Quick Look share a cursor, separate from the checkboxes.
    private(set) var highlightedFile: LargeFile?
    private(set) var phase: Phase = .idle
    private(set) var results = LargeFileResults()
    private(set) var selection: Set<LargeFile.ID> = []
    private(set) var selectedSize: Int64 = 0
    private(set) var lastRemoval: RemovalSummary?
    /// Goes up after each move to the Trash that moved something, so Peta Disk can tell when its map is older.
    private(set) var removals = 0
    /// The last search left the Photos library and the Music and TV folders out, for want of Full Disk Access.
    private(set) var skippedMediaLibraries = false

    private let home: URL
    private let usesSpotlight: Bool
    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var exclusions = ExclusionList()

    init(home: URL = .homeDirectory, usesSpotlight: Bool = true) {
        self.home = home
        self.usesSpotlight = usesSpotlight
    }

    var files: [LargeFile] { results.files }
    var totalSize: Int64 { results.totalSize }
    var selectedFiles: [LargeFile] {
        let selected = selection
        return files.filter { selected.contains($0.id) }
    }

    /// Check only the selected rows, not the entire list. A changed file needs fresh consent.
    private func replaceResults(_ next: LargeFileResults) {
        var bytes: Int64 = 0
        selection = selection.filter { id in
            guard let file = next[id], file == results[id] else { return false }
            bytes += file.size
            return true
        }
        selectedSize = bytes
        if let topFile, next[topFile] == nil { self.topFile = nil }
        if let highlightedFile, next[highlightedFile.id] != highlightedFile { self.highlightedFile = nil }
        results = next
    }

    /// Searches and removals use `list` from now on, and files it blocks go away right away.
    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        let visible = files.filter { !list.blocks($0.url) }
        if visible.count != files.count { replaceResults(LargeFileResults(visible)) }
    }

    func search() {
        guard phase != .removing else { return }
        task?.cancel()
        // Without Full Disk Access, even looking at a file in the Photos library or the Music and TV folders makes
        // macOS ask for a permission of their own, so the search leaves them out.
        let skipped = FullDiskAccess.isGranted(home: home) ? nil : MediaLibraries(home: home)
        let finder = LargeFileFinder(home: home, usesSpotlight: usesSpotlight, skipping: skipped)
        let exclusions = self.exclusions
        let requested = filters
        let criteria = LargeFileFinder.Criteria(
            minimumSize: requested.minimumSize.rawValue, notOpenedSince: requested.lastOpened.cutoff)
        phase = .searching
        let start = Date.now

        task = Task {
            var found = await Background.run { LargeFileResults(finder.find(criteria, excluding: exclusions)) }
            guard !Task.isCancelled else { return }
            // The list may have changed during the search.
            if self.exclusions != exclusions {
                found = LargeFileResults(found.files.filter { !self.exclusions.blocks($0.url) })
            }
            replaceResults(found)
            skippedMediaLibraries = skipped != nil
            lastRemoval = nil
            appliedFilters = requested
            phase = .results
            Log.scan.notice(
                "Large files: \(found.files.count) of \(Log.megabytes(criteria.minimumSize), format: .fixed(precision: 0)) MB or more, in \(Date.now.timeIntervalSince(start), format: .fixed(precision: 1)) s. Media libraries left out: \(skipped != nil ? "yes" : "no", privacy: .public)"
            )
        }
    }

    /// Keeps the list in step with the filters on screen: once a search has run, a filter change searches again.
    func filtersChanged() {
        guard phase == .results || phase == .searching else { return }
        guard filters != appliedFilters else {
            if phase == .searching { cancel() }
            return
        }
        search()
    }

    func cancel() {
        guard phase == .searching else { return }
        task?.cancel()
        task = nil
        if let appliedFilters {
            filters = appliedFilters
            phase = .results
        } else {
            phase = .idle
        }
    }

    func highlight(_ file: LargeFile) {
        guard phase == .results, results[file.id] == file else { return }
        highlightedFile = file
    }

    func moveHighlight(by offset: Int) {
        guard phase == .results, !files.isEmpty else { return }
        if let highlightedFile, let index = results.index(of: highlightedFile.id) {
            self.highlightedFile = files[min(max(index + offset, 0), files.count - 1)]
        } else {
            highlightedFile = topFile.flatMap { results[$0] } ?? files.first
        }
    }

    func toggle(_ file: LargeFile) {
        guard phase == .results, results[file.id] == file else { return }
        if selection.remove(file.id) != nil {
            selectedSize -= file.size
        } else {
            selection.insert(file.id)
            selectedSize += file.size
        }
    }

    func clearSelection() {
        selection.removeAll()
        selectedSize = 0
    }

    func reveal(_ file: LargeFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    func open(_ file: LargeFile) {
        NSWorkspace.shared.open(file.url)
    }

    func moveSelectionToTrash() {
        let targets = selectedFiles
        guard phase == .results, !targets.isEmpty else { return }
        let home = self.home
        let exclusions = self.exclusions
        let record = history?.recorder(for: .largeFiles)
        phase = .removing

        task = Task {
            let report = await Task.detached(priority: .userInitiated) {
                FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions))
                    .remove(targets.map(\.url), method: .moveToTrash, allowedRoots: [home])
            }.value
            let removed = Set(report.removed)
            if !removed.isEmpty {
                replaceResults(LargeFileResults(files.filter { !removed.contains($0.url) }))
                removals += 1
            }
            let bytes = targets.filter { removed.contains($0.url) }.reduce(0) { $0 + $1.size }
            let failed = report.failures.count
            lastRemoval = RemovalSummary(count: removed.count, bytes: bytes, failedCount: failed)
            record?(CleanupSummary(trashedCount: removed.count, trashedBytes: bytes, failedCount: failed))
            Log.removal.notice(
                "Large files: moved \(removed.count) of \(targets.count) to the Trash, \(report.failures.count) failed")
            phase = .results
        }
    }
}
