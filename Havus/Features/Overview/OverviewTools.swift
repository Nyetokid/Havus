import SwiftUI

/// Both the sidebar and Overview read live state from the same page models. Reading it never starts a scan.
@MainActor
struct OverviewTools {
    let systemJunk: JunkCleanerModel
    let developerJunk: JunkCleanerModel
    let browserPrivacy: BrowserPrivacyModel
    let installers: InstallerModel
    let projects: ProjectCleanerModel
    let uninstaller: UninstallerModel
    let largeFiles: LargeFilesModel
    let duplicates: DuplicateFilesModel
    let diskUsage: DiskUsageModel
    let startupItems: StartupItemsModel
    let history: CleanupHistory

    func connectReviews() {
        ReviewLink.connect([
            systemJunk, developerJunk, browserPrivacy, installers, projects, uninstaller, largeFiles, duplicates,
            startupItems,
        ])
    }

    /// Only explicit selections get shortcuts. Junk suggestions aren't a pending decision by themselves.
    var pendingReviews: [SidebarItem] {
        var pages: [SidebarItem] = []
        if browserPrivacy.phase == .results && !browserPrivacy.selection.isEmpty { pages.append(.browserPrivacy) }
        if installers.phase == .results && !installers.selection.isEmpty { pages.append(.installers) }
        if projects.phase == .results && !projects.selection.isEmpty { pages.append(.projects) }
        if largeFiles.phase == .results && !largeFiles.selection.isEmpty { pages.append(.largeFiles) }
        if duplicates.phase == .results && !duplicates.selection.isEmpty { pages.append(.duplicates) }
        return pages
    }

    enum Activity {
        case scanning, cleaning, loading, updating

        var label: LocalizedStringKey {
            switch self {
            case .scanning: "Lagi dipindai…"
            case .cleaning: "Lagi dibersihin…"
            case .loading: "Lagi dimuat…"
            case .updating: "Lagi diperbarui…"
            }
        }
    }

    func activity(for page: SidebarItem) -> Activity? {
        switch page {
        case .systemJunk, .developerJunk:
            let model = page == .systemJunk ? systemJunk : developerJunk
            if case .scanning = model.phase { return .scanning }
            if model.phase == .cleaning { return .cleaning }
        case .browserPrivacy:
            if browserPrivacy.phase == .scanning { return .scanning }
            if browserPrivacy.phase == .cleaning { return .cleaning }
        case .installers:
            if installers.phase == .scanning { return .scanning }
            if installers.phase == .cleaning { return .cleaning }
        case .projects:
            if projects.phase == .scanning { return .scanning }
            if projects.phase == .cleaning { return .cleaning }
        case .largeFiles:
            if largeFiles.phase == .searching { return .scanning }
            if largeFiles.phase == .removing { return .cleaning }
        case .duplicates:
            if duplicates.phase == .scanning { return .scanning }
            if duplicates.phase == .cleaning { return .cleaning }
        case .diskUsage:
            if diskUsage.phase == .scanning || diskUsage.opening != nil { return .scanning }
            if diskUsage.phase == .loading { return .loading }
        case .uninstaller:
            if uninstaller.isRemoving { return .cleaning }
            if uninstaller.isLoadingApps || uninstaller.isLoadingLeftovers { return .loading }
        case .startupItems:
            if !startupItems.pendingChanges.isEmpty { return .updating }
        case .overview, .history, .about: break
        }
        return nil
    }

    /// One completion signal for the live capacity on Overview and the saved map's stale notice.
    var removalCounts: [Int] {
        [
            systemJunk.removals, developerJunk.removals, largeFiles.removals, uninstaller.removals,
            browserPrivacy.removals, startupItems.removals, installers.removals, projects.removals,
            duplicates.removals,
        ]
    }

    var scanningJunk: Bool {
        activity(for: .systemJunk) == .scanning || activity(for: .developerJunk) == .scanning
    }

    var canScanJunk: Bool { !systemJunk.isBusy && !developerJunk.isBusy }

    /// Other tools require their own user action. Never collect a combined size across overlapping scans.
    func toggleJunkScan() {
        if scanningJunk {
            systemJunk.cancel()
            developerJunk.cancel()
        } else if canScanJunk {
            systemJunk.scan()
            developerJunk.scan()
        }
    }
}
