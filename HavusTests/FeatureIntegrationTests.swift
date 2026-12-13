import AppKit
import HavusCore
import SwiftUI
import Testing

@testable import Havus

extension CleanupStateTests {
    /// All three tools see one throwaway home. Simulated moves go to a second temporary directory, not Trash.
    private func scannedTools(home: Fixture, storage: Fixture, defaults: UserDefaults) async throws -> OverviewTools {
        try home.file("Downloads/Setup.pkg")
        try home.file("site/package.json")
        try home.file("site/.next/build-manifest.json")
        try home.file("site/.next/cache/output")
        try home.file("Documents/first.bin")
        try home.file("Documents/second.bin")
        let source = home.url.resolvingSymlinksInPath().pathComponents
        let staging = storage.url
        let simulate: FileRemover.Operation = { url, method in
            try #require(method == .moveToTrash)
            try #require(url.resolvingSymlinksInPath().pathComponents.starts(with: source))
            try FileManager.default.moveItem(at: url, to: staging.appending(component: url.lastPathComponent))
        }
        let later = Date(timeIntervalSinceNow: 10 * 86_400)
        let tools = OverviewTools(
            systemJunk: JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url), operation: simulate),
            developerJunk: JunkCleanerModel(
                group: .developer, scanner: JunkScanner(home: home.url), operation: simulate),
            browserPrivacy: BrowserPrivacyModel(scanner: BrowserCacheScanner(home: home.url), locate: { _ in nil }),
            installers: InstallerModel(
                scanner: InstallerScanner(home: home.url, attachedImages: { [] }), operation: simulate),
            projects: ProjectCleanerModel(scanner: ProjectScanner(home: home.url, now: { later }), operation: simulate),
            uninstaller: UninstallerModel(), largeFiles: LargeFilesModel(home: home.url, usesSpotlight: false),
            duplicates: DuplicateFilesModel(scanner: DuplicateScanner(home: home.url), operation: simulate),
            diskUsage: DiskUsageModel(
                savedMap: staging.appending(path: "Map.plist"), defaults: defaults, home: home.url),
            startupItems: StartupItemsModel(), history: CleanupHistory(defaults: defaults))
        tools.connectReviews()
        tools.history.enabled = true
        tools.installers.history = tools.history
        tools.projects.history = tools.history
        tools.duplicates.history = tools.history
        tools.installers.setAge(.all)
        tools.installers.scan()
        tools.projects.scan(in: home.url.appending(path: "site"))
        tools.duplicates.scan(in: [home.url.appending(path: "Documents")])
        tools.diskUsage.scan()
        try await waitUntil {
            tools.installers.phase == .results && tools.projects.phase == .results
                && tools.duplicates.phase == .results && tools.diskUsage.phase == .results
        }
        await tools.diskUsage.pendingSave?.value
        #expect(tools.history.entries.isEmpty && tools.removalCounts.allSatisfy { $0 == 0 })
        #expect(
            tools.installers.selection.isEmpty && tools.projects.selection.isEmpty && tools.duplicates.selection.isEmpty
        )
        tools.installers.toggle(try #require(tools.installers.items.first))
        tools.projects.toggle(try #require(tools.projects.items.first))
        let group = try #require(tools.duplicates.groups.first)
        tools.duplicates.toggle(group.files[0], in: group)
        return tools
    }

    @Test func cleanupAcrossToolsPreservesKeeperAndUpdatesHistoryMapAndInsights() async throws {
        let home = try Fixture()
        let storage = try Fixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = try await scannedTools(home: home, storage: storage, defaults: defaults)
        #expect(tools.pendingReviews == [.installers, .projects, .duplicates])
        let map = tools.diskUsage
        let baseline = try #require(map.insights)
        let keeper = try #require(tools.duplicates.review.first?.kept.url)
        let navigator = Navigator()
        navigator.selection = .duplicates
        tools.duplicates.clean()
        tools.installers.clean()
        tools.projects.clean()
        navigator.selection = .overview
        let pages: Set<SidebarItem> = [.installers, .projects, .duplicates]
        #expect(pages.allSatisfy { tools.activity(for: $0) == .cleaning })
        try await waitUntil { pages.allSatisfy { tools.activity(for: $0) == nil } }
        #expect(tools.removalCounts.reduce(0, +) == 3 && tools.pendingReviews.isEmpty)
        #expect(FileManager.default.fileExists(atPath: keeper.path))
        #expect(tools.duplicates.groups.isEmpty && tools.installers.items.isEmpty && tools.projects.items.isEmpty)
        let entries = CleanupHistory(defaults: defaults).entries
        #expect(entries.count == 3 && Set(entries.map(\.source)) == pages)
        #expect(entries.allSatisfy { $0.summary.trashedCount == 1 && $0.summary.deletedCount == 0 })
        map.noteRemoval()
        let root = try #require(map.root)
        #expect(map.predatesRemoval(root))
        map.scan()
        try await waitUntil { map.phase == .results }
        await map.pendingSave?.value
        let next = try #require(map.insights)
        #expect(next.mappedBytes < baseline.mappedBytes)
        #expect(map.comparison?.delta == next.mappedBytes - baseline.mappedBytes)
        #expect(Set(map.comparison?.changes.map(\.id) ?? []) == ["Documents", "Downloads", "site"])
        #expect(!map.predatesRemoval(try #require(map.root)))
        navigator.goBack()
        #expect(navigator.selection == .duplicates && tools.duplicates.selection.isEmpty)
    }

    @Test func debugBuildDoesNotTreatItsPlaceholderAsAPublishedVersion() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let published = try #require(AppVersion("99.0.0"))
        defaults.set(published.description, forKey: "UpdateCheck.latestVersion")
        let debug = UpdateCenter(defaults: defaults, counts: false)
        #expect(Bundle.main.versionAndBuild?.hasPrefix("Debug") == true)
        #expect(debug.versionStatus == .published(published))
        #expect(debug.availableUpdate == nil && !debug.isUpToDate)

        // Simulate a collector using cached responses, without making any requests.
        let simulated = UpdateCenter(defaults: defaults, counts: true)
        #expect(simulated.availableUpdate?.version == published)
        let current = try #require(simulated.currentVersion)
        defaults.set(current.description, forKey: "UpdateCheck.latestVersion")
        #expect(UpdateCenter(defaults: defaults, counts: true).isUpToDate)
        #expect(!UpdateCenter(defaults: defaults, counts: false).isUpToDate)
    }

    /// Size the actual detail views without opening a window, a folder picker or a Quick Look panel.
    @Test func populatedPagesFitTheNarrowDetailColumnInBothLanguages() async throws {
        let home = try Fixture()
        let storage = try Fixture()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = try await scannedTools(home: home, storage: storage, defaults: defaults)
        try home.file("Library/Logs/example.log")
        try home.file("Library/Caches/Homebrew/archive")
        try home.file(".Trash/older document")
        tools.toggleJunkScan()
        try await waitUntil { tools.systemJunk.phase == .results && tools.developerJunk.phase == .results }
        let trash = try #require(tools.systemJunk.results.first { $0.id == .trash })
        tools.systemJunk.toggleAll(in: trash)
        try #require(tools.systemJunk.review.moveCount == 1 && tools.systemJunk.review.permanentCount == 1)
        try #require(tools.developerJunk.review.moveCount == 1)
        let updates = UpdateCenter(defaults: defaults, counts: false)
        let navigator = Navigator()
        let exclusions = ExclusionStore(defaults: defaults)
        let permissions = PermissionCenter(hasFullDiskAccess: false)
        let browser = BrowserPrivacyModel(
            scanner: BrowserCacheScanner(home: home.url), locate: { _ in home.url }, runningCheck: { _ in false },
            operation: { _, _ in Issue.record("Layout must not move browser data") })
        for file in ["Preferences", "History", "Cookies", "IndexedDB/https_example.test_0.indexeddb.leveldb/CURRENT"] {
            try home.file("Library/Application Support/Google/Chrome/Default/\(file)")
        }
        for file in ["prefs.js", "formhistory.sqlite", "cookies.sqlite"] {
            try home.file("Library/Application Support/Firefox/Profiles/example.default-release/\(file)")
        }
        browser.scan(hasFullDiskAccess: false)
        try await waitUntil { browser.phase == .results }
        let data = browser.rows.flatMap(\.items)
        try #require(data.count == 5 && browser.selection.isEmpty)
        #expect(Set(data.map(\.reviewTitle)).count == 5)
        for item in data { browser.toggle(item) }
        browser.expandedGuides = [.chrome, .safari]
        for language in ["id", "en"] {
            func check<V: View>(_ page: V) {
                let host = NSHostingController(
                    rootView: page.environment(\.locale, Locale(identifier: language))
                        .environment(navigator).environment(updates).environment(exclusions).environment(permissions))
                let proposed = CGSize(width: 649, height: 500)
                let size = host.sizeThatFits(in: proposed)
                #expect(size.width > 0 && size.width <= proposed.width, "\(V.self) / \(language): \(size)")
                #expect(size.height > 0 && size.height <= proposed.height, "\(V.self) / \(language): \(size)")
            }
            check(OverviewView(tools: tools) { _ in })
            check(JunkCleanerView(model: tools.systemJunk, page: .systemJunk))
            check(JunkCleanerView(model: tools.developerJunk, page: .developerJunk))
            check(BrowserPrivacyView(model: browser))
            check(ProjectCleanerView(model: tools.projects))
            check(InstallerView(model: tools.installers))
            check(DuplicateFilesView(model: tools.duplicates))
            for display in [DiskUsageModel.Display.size, .changes, .insights] {
                tools.diskUsage.display = display
                check(DiskUsageView(model: tools.diskUsage))
            }
        }
        #expect(tools.history.entries.isEmpty && tools.removalCounts.allSatisfy { $0 == 0 })
    }
}
