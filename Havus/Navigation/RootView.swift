import AppKit
import HavusCore
import SwiftUI
import os

struct RootView: View {
    @Environment(PermissionCenter.self) private var permissions
    @Environment(UpdateCenter.self) private var updates
    @Environment(ExclusionStore.self) private var exclusions
    @Environment(Navigator.self) private var navigator
    @Environment(ProblemReportCenter.self) private var problemReports
    @State private var systemJunk = JunkCleanerModel(group: .system)
    @State private var developerJunk = JunkCleanerModel(group: .developer)
    @State private var browserPrivacy = BrowserPrivacyModel()
    @State private var installers = InstallerModel()
    @State private var projects = ProjectCleanerModel()
    @State private var uninstaller = UninstallerModel()
    @State private var largeFiles = LargeFilesModel()
    @State private var duplicates = DuplicateFilesModel()
    @State private var diskUsage = DiskUsageModel()
    @State private var startupItems = StartupItemsModel()
    @State private var history = CleanupHistory()
    /// Whether the welcome sheet was answered to the end.
    @AppStorage("Onboarding.done") private var hasOnboarded = false
    @State private var isShowingOnboarding = false

    var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                row(.overview)
                Section("Bersihin") {
                    row(.systemJunk, badge: systemJunk.badge)
                    row(.developerJunk, badge: developerJunk.badge)
                    row(.projects)
                    row(.browserPrivacy, badge: browserPrivacy.badge)
                    row(.installers)
                }
                Section("Kelola") {
                    row(.uninstaller)
                    row(.largeFiles)
                    row(.duplicates)
                    row(.diskUsage)
                    row(.startupItems)
                    row(.history)
                }
            }
            // No wider than it opens: the window's minimum width counts on it (see HavusApp), and macOS remembers the
            // width between launches. Every name fits from the minimum up.
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 250)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AboutSidebarFooter(isSelected: selection == .about) { selection = .about }
            }
        } detail: {
            // The page's name and what it's for sit in the toolbar, like in Finder and System Settings, so the page
            // itself starts with its content.
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(Text(selection.title))
                .navigationSubtitle(Text(selection.subtitle))
        }
        .updateCheckAlert(updates)
        .updateNoticeAlert(updates)
        .problemReportAlert(problemReports)
        // Once, on the first launch. Someone who already answered the update question before the sheet existed has
        // been using Havus, so they skip it. Without the sheet, whoever has the daily check on but hasn't been told
        // what it sends hears it once in a notice. A new crash report isn't offered on top of either: it waits for the
        // next launch.
        .onAppear {
            // The models outlive their pages. Record at completion, even after navigating away.
            systemJunk.history = history
            developerJunk.history = history
            browserPrivacy.history = history
            installers.history = history
            projects.history = history
            largeFiles.history = history
            duplicates.history = history
            uninstaller.history = history
            startupItems.history = history
            isShowingOnboarding = !hasOnboarded && !updates.hasChosenAutomaticChecks
            if !isShowingOnboarding && !updates.showNoticeIfNeeded() {
                problemReports.offerNewCrashReport()
            }
        }
        .sheet(isPresented: $isShowingOnboarding) {
            OnboardingView {
                hasOnboarded = true
                isShowingOnboarding = false
            }
        }
        // Every page scans and removes with the latest list, and drops results the user just excluded.
        .onChange(of: exclusions.list, initial: true) { _, list in
            Log.app.notice("Exclusion list: \(list.urls.count) items")
            systemJunk.setExclusions(list)
            developerJunk.setExclusions(list)
            browserPrivacy.setExclusions(list)
            installers.setExclusions(list)
            projects.setExclusions(list)
            uninstaller.setExclusions(list)
            largeFiles.setExclusions(list)
            duplicates.setExclusions(list)
            diskUsage.setExclusions(list)
            startupItems.setExclusions(list)
        }
        // A disk map from before a cleanup may still show what it removed, and Peta Disk says so.
        .onChange(
            of: [
                systemJunk.removals, developerJunk.removals, largeFiles.removals, uninstaller.removals,
                browserPrivacy.removals, startupItems.removals, installers.removals, projects.removals,
                duplicates.removals,
            ]
        ) {
            diskUsage.noteRemoval()
        }
        .task { updates.checkIfDue() }
        // The available cache size also appears on Overview, even while Browser Privacy isn't on screen.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) {
            _ in
            browserPrivacy.refreshRunning()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        ) { _ in
            browserPrivacy.refreshRunning()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browserPrivacy.refreshRunning()
            permissions.refresh()
            updates.checkIfDue()
        }
    }

    /// The page on screen. The menu bar can change it too, so it lives in the shared `Navigator`.
    private var selection: SidebarItem {
        get { navigator.selection }
        nonmutating set { navigator.selection = newValue }
    }

    /// The sidebar never ends up with nothing selected.
    private var sidebarSelection: Binding<SidebarItem?> {
        Binding(get: { selection }, set: { if let item = $0 { selection = item } })
    }

    private func row(_ item: SidebarItem, badge: String? = nil) -> some View {
        Label(item.title, systemImage: item.symbol)
            .badge(badge.map { Text($0) })
            .tag(item)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(
                tools: OverviewTools(
                    systemJunk: systemJunk, developerJunk: developerJunk, browserPrivacy: browserPrivacy,
                    installers: installers, projects: projects, uninstaller: uninstaller, largeFiles: largeFiles,
                    duplicates: duplicates, diskUsage: diskUsage, startupItems: startupItems, history: history)
            ) { selection = $0 }
        case .systemJunk:
            JunkCleanerView(model: systemJunk, page: .systemJunk)
        case .developerJunk:
            JunkCleanerView(model: developerJunk, page: .developerJunk)
        case .projects:
            ProjectCleanerView(model: projects)
        case .browserPrivacy:
            BrowserPrivacyView(model: browserPrivacy)
        case .installers:
            InstallerView(model: installers)
        case .uninstaller:
            UninstallerView(model: uninstaller)
        case .largeFiles:
            LargeFilesView(model: largeFiles)
        case .duplicates:
            DuplicateFilesView(model: duplicates)
        case .diskUsage:
            DiskUsageView(model: diskUsage)
        case .startupItems:
            StartupItemsView(model: startupItems) { app in
                uninstaller.show(app)
                selection = .uninstaller
            }
        case .history:
            CleanupHistoryView(history: history)
        case .about:
            AboutView()
        }
    }
}
