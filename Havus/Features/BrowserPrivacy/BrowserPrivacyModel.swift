import AppKit
import HavusCore
import Observation
import os

@MainActor
@Observable
final class BrowserPrivacyModel {
    enum Phase: Equatable {
        case idle, scanning, results, cleaning
    }

    struct Row: Identifiable, Sendable {
        let browser: WebBrowser
        let app: URL
        var items: [BrowserCacheScanner.Item]
        let unreadable: Bool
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
        guard phase == .results, !running.contains(item.browser), !cleared.contains(item.id) else { return }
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
        selection.subtract(rows.filter { running.contains($0.browser) }.flatMap(\.items).map(\.id))
    }

    nonisolated private static func isRunning(_ browser: WebBrowser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).isEmpty
    }

    func setExclusions(_ list: ExclusionList) {
        guard exclusions != list else { return }
        exclusions = list
        for index in rows.indices {
            rows[index].items.removeAll { list.blocks($0.url) }
        }
        selection.formIntersection(rows.flatMap(\.items).map(\.id))
    }

    func scan(hasFullDiskAccess: Bool) {
        guard phase != .cleaning, phase != .scanning else { return }
        phase = .scanning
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
                        Row(browser: browser, app: app, items: result.items, unreadable: result.hasUnreadableLocations))
                }
                return results
            }
            guard !Task.isCancelled else { return }
            rows = scanned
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
                "Browser caches: \(self.rows.count) browsers, \(self.rows.filter(\.unreadable).count) incomplete")
        }
    }

    func cancelScan() {
        guard phase == .scanning else { return }
        task?.cancel()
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
                let list = exclusions
                let moved = await Background.run {
                    scanner.moveToTrash(
                        item, excluding: list, isRunning: runningCheck, operation: operation)
                }
                if moved {
                    cleared.insert(item.id)
                    selection.remove(item.id)
                    summary.trashedCount += 1
                    summary.trashedBytes += item.size
                } else {
                    summary.failedCount += 1
                }
            }
            Log.removal.notice(
                "Browser caches: \(items.count) selected, \(summary.failedCount) skipped, \(Log.megabytes(summary.trashedBytes), format: .fixed(precision: 1)) MB to the Trash"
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
