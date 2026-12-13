import AppKit
import HavusCore
import Observation
import os

@MainActor
@Observable
final class BrowserPrivacyModel: ReviewOwner {
    let reviewLink = ReviewLink()
    private(set) var issues: [URL: ReviewedMove] = [:]

    func retry(_ url: URL) {
        guard issues[url]?.canRetry == true, !selection.contains(url),
            let item = remaining.first(where: { $0.id == url })
        else { return }
        toggle(item)
    }

    func invalidate(_ paths: RemovedPaths) {
        if let pendingMove, paths.overlaps(pendingMove.item.url) { pendingMove.task.cancel() }
        issues = issues.filter { !paths.overlaps($0.key) }
        for index in rows.indices { rows[index].items.removeAll { paths.overlaps($0.url) } }
        selection.formIntersection(rows.flatMap(\.items).map(\.id))
    }

    enum Phase: Equatable {
        case idle, scanning, results, cleaning
    }

    struct Row: Identifiable, Sendable {
        let browser: WebBrowser
        let app: URL
        var items: [BrowserCacheScanner.Item]
        let unreadable: Bool
        let skippedData: Bool
        var id: WebBrowser { browser }
    }

    private(set) var phase: Phase = .idle
    private(set) var rows: [Row] = []
    private(set) var running: Set<WebBrowser> = []
    private(set) var selection: Set<URL> = []
    private(set) var removals = 0
    private(set) var cleared: Set<URL> = []
    var lastCleanup: CleanupSummary?
    var topRow: WebBrowser?
    var expandedGuides: Set<WebBrowser> = []
    @ObservationIgnored var history: CleanupHistory?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingMove: (item: BrowserCacheScanner.Item, task: Task<ReviewedMove, Never>)?
    @ObservationIgnored private var exclusions = ExclusionList()
    @ObservationIgnored private let scanner: BrowserCacheScanner
    @ObservationIgnored private let operation: FileRemover.Operation
    @ObservationIgnored private let locate: (WebBrowser) -> URL?
    @ObservationIgnored private let runningCheck: @Sendable (WebBrowser) -> Bool

    init(
        scanner: BrowserCacheScanner = BrowserCacheScanner(),
        locate: @escaping (WebBrowser) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) },
        runningCheck: @escaping @Sendable (WebBrowser) -> Bool = BrowserPrivacyModel.isRunning,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) {
        self.scanner = scanner
        self.locate = locate
        self.runningCheck = runningCheck
        self.operation = operation
    }

    private var remaining: [BrowserCacheScanner.Item] { rows.flatMap(\.items).filter { !cleared.contains($0.id) } }
    var totalSize: Int64 { remaining.reduce(0) { $0 + $1.size } }
    var inUseSize: Int64 { remaining.filter { running.contains($0.browser) }.reduce(0) { $0 + $1.size } }
    var availableSize: Int64 { totalSize - inUseSize }
    var badge: String? {
        guard phase == .results, availableSize > 0 else { return nil }
        return Format.bytes(availableSize)
    }
    var selectedItems: [BrowserCacheScanner.Item] {
        remaining.filter { !running.contains($0.browser) && selection.contains($0.id) }
    }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    func toggle(_ item: BrowserCacheScanner.Item) {
        guard phase == .results, !running.contains(item.browser), !cleared.contains(item.id),
            rows.contains(where: { $0.items.contains { $0.id == item.id } })
        else { return }
        if !selection.insert(item.id).inserted { selection.remove(item.id) }
    }

    func clearSelection() { selection = [] }

    func requestQuit(_ browser: WebBrowser) {
        // A normal quit request lets the browser ask about downloads or unsaved work. Never force it to stop.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: browser.id) {
            app.terminate()
        }
    }

    func refreshRunning() {
        guard !rows.isEmpty else { return }
        running = Set(rows.map(\.browser).filter(runningCheck))
        if let pendingMove, running.contains(pendingMove.item.browser) { pendingMove.task.cancel() }
        selection.subtract(rows.filter { running.contains($0.browser) }.flatMap(\.items).map(\.id))
    }

    nonisolated private static func isRunning(_ browser: WebBrowser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).isEmpty
    }

    func setExclusions(_ list: ExclusionList) {
        guard exclusions != list else { return }
        exclusions = list
        if let pendingMove, list.blocks(pendingMove.item.url) { pendingMove.task.cancel() }
        issues = issues.filter { !list.blocks($0.key) }
        for index in rows.indices {
            rows[index].items.removeAll { list.blocks($0.url) }
        }
        selection.formIntersection(rows.flatMap(\.items).map(\.id))
    }

    func scan(hasFullDiskAccess: Bool) {
        guard phase != .cleaning, phase != .scanning else { return }
        phase = .scanning
        reviewLink.beginScan()
        let apps = WebBrowser.allCases.compactMap { browser in
            locate(browser).map { (browser, $0) }
        }
        let scanner = self.scanner
        let list = exclusions
        task = Task {
            let scanned = await Background.run {
                var results: [Row] = []
                for (browser, app) in apps {
                    if Task.isCancelled { break }
                    let result = scanner.scan(browser, hasFullDiskAccess: hasFullDiskAccess, excluding: list)
                    results.append(
                        Row(
                            browser: browser, app: app, items: result.items, unreadable: result.hasUnreadableLocations,
                            skippedData: result.hasSkippedData))
                }
                return results
            }
            guard !Task.isCancelled else { return }
            rows = scanned
            issues = [:]
            reviewLink.finishScan()
            selection = []
            cleared = []
            lastCleanup = nil
            for index in rows.indices {
                rows[index].items.removeAll { exclusions.blocks($0.url) }
            }
            refreshRunning()
            // Rank once per scan. Don't move the row out from under the pointer when a browser quits.
            let active = running
            func rank(_ row: Row) -> Int {
                if row.items.isEmpty { return 2 }
                return active.contains(row.browser) ? 1 : 0
            }
            rows.sort { rank($0) < rank($1) }
            phase = .results
            Log.scan.notice(
                "Browser privacy: \(self.rows.count) browsers, \(self.rows.filter { $0.unreadable || $0.skippedData }.count) incomplete"
            )
        }
    }

    func cancelScan() {
        guard phase == .scanning else { return }
        task?.cancel()
        reviewLink.cancelScan()
        phase = rows.isEmpty ? .idle : .results
    }

    func clean() {
        let items = selectedItems
        guard phase == .results, !items.isEmpty else { return }
        let record = history?.recorder(for: .browserPrivacy)
        phase = .cleaning
        let scanner = self.scanner
        let operation = self.operation
        let runningCheck = self.runningCheck
        task = Task {
            var summary = CleanupSummary()
            for item in items {
                guard selection.contains(item.id) else {
                    summary.failedCount += 1
                    continue
                }
                let list = exclusions
                let check = Task.detached(priority: .userInitiated) {
                    scanner.moveResult(item, excluding: list, isRunning: runningCheck, operation: operation)
                }
                pendingMove = (item, check)
                let outcome = await check.value
                pendingMove = nil
                if outcome == .moved {
                    issues.removeValue(forKey: item.id)
                    reviewLink.publish([item.url])
                    cleared.insert(item.id)
                    selection.remove(item.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += item.size
                } else {
                    if selection.contains(item.id) { issues[item.id] = outcome }
                    if outcome == .changed || outcome == .blocked {
                        for index in rows.indices { rows[index].items.removeAll { $0.id == item.id } }
                    }
                    summary.failedCount += 1
                }
            }
            Log.removal.notice(
                "Browser privacy: \(items.count) selected, \(summary.failedCount) skipped, \(Log.megabytes(summary.trashedBytes), format: .fixed(precision: 1)) MB to the Trash"
            )
            if summary.trashedCount > 0 { removals += 1 }
            selection = []
            record?(summary)
            lastCleanup = summary
            refreshRunning()
            phase = .results
        }
    }
}
