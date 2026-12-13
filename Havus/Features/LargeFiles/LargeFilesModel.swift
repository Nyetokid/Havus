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
    private(set) var phase: Phase = .idle
    private(set) var files: [LargeFile] = []
    var selection: Set<LargeFile.ID> = []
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

    var selectedFiles: [LargeFile] {
        let selected = selection
        return files.filter { selected.contains($0.id) }
    }
    var selectedSize: Int64 {
        let selected = selection
        guard !selected.isEmpty else { return 0 }
        return files.reduce(0) { selected.contains($1.id) ? $0 + $1.size : $0 }
    }
    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Searches and removals use `list` from now on, and files it blocks go away right away.
    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        exclusions = list
        files.removeAll { list.blocks($0.url) }
        selection.formIntersection(files.map(\.id))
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
            var found = await Background.run { finder.find(criteria, excluding: exclusions) }
            guard !Task.isCancelled else { return }
            // The list may have changed during the search.
            if self.exclusions != exclusions {
                found.removeAll { self.exclusions.blocks($0.url) }
            }
            // Don't transfer consent to a changed file, or to a result hidden by the new filters.
            let reviewed = Set(selectedFiles)
            selection = Set(found.filter(reviewed.contains).map(\.id))
            if let topFile, !found.contains(where: { $0.id == topFile }) { self.topFile = nil }
            files = found
            skippedMediaLibraries = skipped != nil
            lastRemoval = nil
            appliedFilters = requested
            phase = .results
            Log.scan.notice(
                "Large files: \(found.count) of \(Log.megabytes(criteria.minimumSize), format: .fixed(precision: 0)) MB or more, in \(Date.now.timeIntervalSince(start), format: .fixed(precision: 1)) s. Media libraries left out: \(skipped != nil ? "yes" : "no", privacy: .public)"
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

    func toggle(_ file: LargeFile) {
        guard phase == .results else { return }
        if selection.contains(file.id) {
            selection.remove(file.id)
        } else {
            selection.insert(file.id)
        }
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
            files.removeAll { removed.contains($0.url) }
            selection.subtract(removed)
            if !removed.isEmpty {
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
