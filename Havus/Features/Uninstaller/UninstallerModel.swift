import AppKit
import HavusCore
import Observation
import os

struct UninstallOutcome: Equatable {
    let appName: String
    let removedApp: Bool
    let removedLeftovers: Int
    let bytes: Int64
    let failedCount: Int
    /// The app was requested but didn't move. Its data must stay in place.
    let appBlocked: Bool
    let reviewChanged: Bool
}

@MainActor
@Observable
final class UninstallerModel: ReviewOwner {
    let reviewLink = ReviewLink()

    func invalidate(_ paths: RemovedPaths) {
        revokePending(where: paths.overlaps)
        leftovers.removeAll { paths.overlaps($0.url) }
        leftoverSelection.formIntersection(leftovers.map(\.id))
        failedLeftovers.removeAll(where: paths.overlaps)
    }

    private(set) var apps: [InstalledApp] = []
    private(set) var isLoadingApps = false
    private(set) var sizes: [InstalledApp.ID: Int64] = [:]
    var searchText = ""
    var topApp: InstalledApp.ID?
    var topComponent: URL?

    private(set) var selectedAppID: InstalledApp.ID?
    private(set) var leftovers: [Leftover] = []
    private(set) var isLoadingLeftovers = false
    var leftoverSelection: Set<Leftover.ID> = []
    var includesApp = true
    /// The selected app is on the exclusion list, so it can't be removed. Its leftovers still can.
    private(set) var isSelectedAppExcluded = false
    private(set) var isSelectedAppRunning = false
    private(set) var isRemoving = false
    private(set) var outcome: UninstallOutcome?
    /// Goes up after each removal that moved something, so Peta Disk can tell when its map is older.
    private(set) var removals = 0

    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private let catalog: AppCatalog
    @ObservationIgnored private let finder: LeftoverFinder
    @ObservationIgnored private let operation: FileRemover.Operation
    private(set) var failedLeftovers: [URL] = []

    init(
        catalog: AppCatalog = AppCatalog(), finder: LeftoverFinder = LeftoverFinder(),
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.catalog = catalog
        self.finder = finder
        self.operation = operation
    }
    @ObservationIgnored private var appsTask: Task<Void, Never>?
    @ObservationIgnored private var leftoverTask: Task<Void, Never>?
    @ObservationIgnored private var exclusions = ExclusionList()
    @ObservationIgnored private var pendingRemoval: OSAllocatedUnfairLock<Set<URL>>?
    /// An app to select once the list is loaded, asked for by ``show(_:)``.
    @ObservationIgnored private var appToShow: InstalledApp?
    /// Apps whose size is being measured, so reading the list again doesn't measure them twice.
    @ObservationIgnored private var measuring: Set<InstalledApp.ID> = []

    var filteredApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedAppID } }

    var selectedLeftovers: [Leftover] { leftovers.filter { leftoverSelection.contains($0.id) } }

    var selectedBytes: Int64 {
        let appBytes = includesApp ? (selectedAppID.flatMap { sizes[$0] } ?? 0) : 0
        return selectedLeftovers.reduce(appBytes) { $0 + $1.size }
    }

    var canRemove: Bool {
        selectedApp != nil && !isSelectedAppRunning && !isRemoving && !isLoadingLeftovers
            && (includesApp || !leftoverSelection.isEmpty)
    }

    // MARK: - Loading

    /// Reads the list of apps, and again each time it's called, such as when the page opens, so apps installed or
    /// moved to the Trash since show up as they are. Only new and changed apps are measured.
    func loadApps() {
        guard !isLoadingApps, !isRemoving else { return }
        isLoadingApps = true
        let catalog = self.catalog

        appsTask = Task {
            let found = await Task.detached(priority: .userInitiated) { catalog.installedApps() }.value
            isLoadingApps = false
            let known = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if found != apps {
                Log.scan.notice("Uninstaller: \(found.count) apps")
                apps = found
            }
            if selectedAppID != nil, selectedApp == nil {
                // Gone since it was selected, such as to the Trash in Finder.
                select(nil)
            }
            if let app = appToShow {
                appToShow = nil
                select(matching: app)
            }
            await measureSizes(of: found.filter { known[$0.id] != $0 && !measuring.contains($0.id) })
        }
    }

    /// Selects `app`, for example from Jalan Otomatis. Waits for the list when it isn't loaded yet, or doesn't have
    /// the app yet.
    func show(_ app: InstalledApp) {
        searchText = ""
        if apps.isEmpty || !select(matching: app) {
            appToShow = app
            loadApps()
        }
    }

    /// Selects the app in the list at the same location, if it's there.
    @discardableResult
    private func select(matching app: InstalledApp) -> Bool {
        let path = app.url.standardizedFileURL.path(percentEncoded: false)
        guard let match = apps.first(where: { $0.url.standardizedFileURL.path(percentEncoded: false) == path })
        else { return false }
        select(match.id)
        return true
    }

    /// Measures app sizes a few at a time, so the list fills in progressively.
    private func measureSizes(of apps: [InstalledApp]) async {
        let ids = Set(apps.map(\.id))
        measuring.formUnion(ids)
        defer { measuring.subtract(ids) }
        await withTaskGroup(of: (InstalledApp.ID, Int64).self) { group in
            var pending = apps.makeIterator()
            for _ in 0..<3 {
                guard let app = pending.next() else { break }
                group.addTask { (app.id, DirectorySize.allocatedSize(of: app.url)) }
            }
            for await (id, size) in group {
                sizes[id] = size
                if let app = pending.next() {
                    group.addTask { (app.id, DirectorySize.allocatedSize(of: app.url)) }
                }
            }
        }
    }

    func select(_ id: InstalledApp.ID?) {
        guard !isRemoving else { return }
        leftoverTask?.cancel()
        reviewLink.cancelScan()
        selectedAppID = id
        topComponent = nil
        leftovers = []
        leftoverSelection = []
        isSelectedAppExcluded = selectedApp.map { self.exclusions.blocks($0.url) } ?? false
        includesApp = !isSelectedAppExcluded
        outcome = nil
        failedLeftovers = []
        refreshRunningState()
        guard let app = selectedApp else {
            isLoadingLeftovers = false
            return
        }

        isLoadingLeftovers = true
        reviewLink.beginScan()
        let finder = self.finder
        let exclusions = self.exclusions
        let otherApps = Set(apps.map(\.bundleIdentifier)).subtracting([app.bundleIdentifier])
        leftoverTask = Task {
            var found = await Background.run {
                finder.leftovers(for: app, otherBundleIdentifiers: otherApps, excluding: exclusions)
            }
            guard !Task.isCancelled, selectedAppID == app.id else { return }
            // The list may have changed while Havus was looking.
            if self.exclusions != exclusions {
                found.removeAll { self.exclusions.blocks($0.url) }
            }
            leftovers = found
            // Matches by name or by the start of a bundle identifier need a human look, so they start unselected.
            leftoverSelection = Set(found.filter { $0.match == .bundleIdentifier }.map(\.id))
            reviewLink.finishScan()
            isLoadingLeftovers = false
            Log.scan.notice(
                "Uninstaller: \(found.count) leftovers of \(app.bundleIdentifier, privacy: .private(mask: .hash)), \(self.leftoverSelection.count) by bundle identifier"
            )
        }
    }

    func toggleLeftover(_ leftover: Leftover) {
        if leftoverSelection.contains(leftover.id) {
            leftoverSelection.remove(leftover.id)
        } else {
            leftoverSelection.insert(leftover.id)
        }
    }

    /// A revoked target stays out of this batch even if the exclusion is removed again.
    private func revokePending(where blocks: (URL) -> Bool) {
        guard let pendingRemoval else { return }
        // Resolve exclusion paths outside the lock. Only the main actor changes the set.
        let revoked = pendingRemoval.withLock { $0 }.filter(blocks)
        pendingRemoval.withLock { $0.subtract(revoked) }
    }

    /// Finding and removing use `list` from now on, and leftovers it blocks go away right away.
    func setExclusions(_ list: ExclusionList) {
        guard list != exclusions else { return }
        revokePending(where: list.blocks)
        exclusions = list
        failedLeftovers.removeAll(where: list.blocks)
        leftovers.removeAll { list.blocks($0.url) }
        leftoverSelection.formIntersection(leftovers.map(\.id))
        isSelectedAppExcluded = selectedApp.map { list.blocks($0.url) } ?? false
        if isSelectedAppExcluded {
            includesApp = false
        }
    }

    // MARK: - Running apps

    func refreshRunningState() {
        guard let app = selectedApp else {
            isSelectedAppRunning = false
            return
        }
        isSelectedAppRunning = !NSRunningApplication.runningApplications(
            withBundleIdentifier: app.bundleIdentifier
        ).isEmpty
    }

    func quitSelectedApp() {
        guard let app = selectedApp else { return }
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier) {
            running.terminate()
        }
    }

    // MARK: - Removing

    func removeSelection() {
        // The app may have been opened since it was selected.
        refreshRunningState()
        guard canRemove, let app = selectedApp else { return }
        guard !includesApp || !isSelectedAppExcluded else { return }
        let appTargets = includesApp ? [app.url] : []
        let leftoverTargets = selectedLeftovers
        let approved = OSAllocatedUnfairLock(initialState: Set(appTargets + leftoverTargets.map(\.url)))
        pendingRemoval = approved
        let operation: FileRemover.Operation = { [operation = self.operation] url, method in
            guard approved.withLock({ $0.contains(url) }) else { throw CancellationError() }
            try operation(url, method)
        }
        let appSize = sizes[app.id] ?? 0
        let appRoots = catalog.searchRoots
        let finder = self.finder
        let exclusions = self.exclusions
        let record = history?.recorder(for: .uninstaller)
        isRemoving = true

        Task {
            let (appReport, leftoverReport) = await Task.detached(priority: .userInitiated) {
                let remover = FileRemover(
                    pathGuard: PathGuard(home: finder.home, exclusions: exclusions), operation: operation)
                let app = remover.remove(appTargets, method: .moveToTrash, allowedRoots: appRoots)
                // A failed uninstall is never consent to reset an installed app.
                let mayRemoveData = appTargets.isEmpty || !app.removed.isEmpty
                return (app, finder.remove(mayRemoveData ? leftoverTargets : [], with: remover))
            }.value

            pendingRemoval = nil
            let remaining = approved.withLock { $0 }
            let removedApp = !appReport.removed.isEmpty
            failedLeftovers = leftoverReport.failures.map(\.url).filter(remaining.contains)
            let reviewChanged = (appReport.failures + leftoverReport.failures).contains { !remaining.contains($0.url) }
            let removedLeftoverURLs = Set(leftoverReport.removed)
            Log.removal.notice(
                "Uninstaller: \(app.bundleIdentifier, privacy: .private(mask: .hash)): app moved to the Trash: \(removedApp ? "yes" : appTargets.isEmpty ? "not chosen" : "no", privacy: .public), leftovers moved: \(removedLeftoverURLs.count) of \(leftoverTargets.count), \(appReport.failures.count + leftoverReport.failures.count) failed"
            )
            let leftoverBytes = leftoverTargets.filter { removedLeftoverURLs.contains($0.url) }.reduce(0) {
                $0 + $1.size
            }
            if removedApp {
                apps.removeAll { $0.id == app.id }
                selectedAppID = nil
                leftovers = []
            } else {
                // A reset or a failed uninstall leaves the app here. Keep its remaining files in view.
                leftovers.removeAll { removedLeftoverURLs.contains($0.url) }
                includesApp = !appReport.failures.isEmpty && remaining.contains(app.url) && !isSelectedAppExcluded
            }
            if removedApp || !removedLeftoverURLs.isEmpty {
                reviewLink.publish(appReport.removed + leftoverReport.removed)
                removals += 1
            }
            leftoverSelection = []
            isRemoving = false
            let bytes = (removedApp ? appSize : 0) + leftoverBytes
            let failed = appReport.failures.count + leftoverReport.failures.count
            record?(
                CleanupSummary(
                    trashedCount: appReport.removed.count + removedLeftoverURLs.count,
                    trashedBytes: bytes, failedCount: failed))
            outcome = UninstallOutcome(
                appName: app.name,
                removedApp: removedApp,
                removedLeftovers: removedLeftoverURLs.count,
                bytes: bytes,
                failedCount: failed,
                appBlocked: !appReport.failures.isEmpty,
                reviewChanged: reviewChanged
            )
        }
    }
}
