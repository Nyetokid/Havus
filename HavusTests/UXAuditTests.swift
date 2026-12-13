import Foundation
import HavusCore
import Testing
import os

@testable import Havus

extension CleanupStateTests {
    @Test func mixedReviewMovesOnlyOrdinaryItemsOrDeletesOnlyReviewedTrash() async throws {
        let home = try Fixture()
        for index in 0..<6 { try home.file(".Trash/item\(index)", bytes: index == 0 ? 0 : 8192) }
        try home.file("Library/Logs/one")
        try home.file("Library/Logs/two")
        let methods = OSAllocatedUnfairLock(initialState: [FileRemover.Method]())
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { _, method in
            methods.withLock { $0.append(method) }
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        model.toggleAll(in: try #require(model.results.first { $0.id == .trash }))
        let review = model.review
        #expect(review.moveCount == 2 && review.permanentCount == 6)
        #expect(review.moveBytes > 0 && review.permanentBytes > 0)
        #expect(review.moveBytes + review.permanentBytes == review.bytes)
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(methods.withLock { $0 } == [.moveToTrash, .moveToTrash])
        #expect(model.lastCleanup?.deletedCount == 0 && model.selection.isEmpty)
        model.scan()
        try await waitUntil { model.phase == .results }
        model.toggleAll(in: try #require(model.results.first { $0.id == .trash }))
        try home.file(".Trash/new")
        model.deleteSelectedTrash()
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.deletedCount == 6 && model.lastCleanup?.trashedCount == 0)
        #expect(model.review.moveCount == 2 && model.review.permanentCount == 0)
    }

    @Test func permanentReviewSkipsReplacementAndNeverOffersItForOneClickRetry() async throws {
        let home = try Fixture()
        try home.file(".Trash/old")
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { _, _ in
            Issue.record("A replacement cannot inherit permanent deletion consent")
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        let target = home.url.appending(path: ".Trash/old")
        let preview = await model.scanTrashForReview()
        let reviewed = try #require(preview)
        try Data(repeating: 0, count: 8192).write(to: target, options: .atomic)
        model.emptyTrash(reviewed)
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.deletedCount == 0 && model.lastCleanup?.failedCount == 1)
        let issue = try #require(model.issues.first)
        #expect(issue.value == .changed)
        model.retry(issue.key)
        #expect(model.selection.isEmpty && model.removals == 0)
    }

    @Test func removalDuringScanIsNotResurrectedAndDoesNotMatchSimilarNames() async throws {
        let home = try Fixture()
        try home.file("Downloads/Archive.pkg")
        try home.file("Downloads/Archive.pkg.old.pkg")
        let installers = InstallerModel(scanner: InstallerScanner(home: home.url, attachedImages: { [] }))
        let other = DuplicateFilesModel(scanner: DuplicateScanner(home: home.url))
        ReviewLink.connect([installers, other])
        installers.setAge(.all)
        installers.scan()
        other.reviewLink.publish([home.url.appending(path: "Downloads/Archive.pkg")])
        try await waitUntil { installers.phase == .results }
        #expect(installers.items.map(\.url.lastPathComponent) == ["Archive.pkg.old.pkg"])
        // Removal events apply only to current or already-running reviews, not future scans.
        installers.scan()
        try await waitUntil { installers.phase == .results }
        #expect(installers.items.count == 2 && installers.selection.isEmpty)
    }

    @Test func duplicateReviewKeepsDifferingComponentsVisible() {
        let urls = ["2024", "2025", "2026"].map {
            URL(filePath: "/example/campaign/archive/\($0)/final/video/Video.mov")
        }
        let labels = DuplicateFilesModel.labels(for: urls)
        #expect(urls.compactMap { labels[$0] } == ["2024/…/Video.mov", "2025/…/Video.mov", "2026/…/Video.mov"])
        let siblings = ["A", "B"].map { URL(filePath: "/example/\($0)") }
        #expect(Set(DuplicateFilesModel.labels(for: siblings).values) == ["A", "B"])
    }

    @Test func duplicateAndLargeFileReviewsStayInSyncInBothDirections() async throws {
        let home = try Fixture()
        let folder = home.url.appending(path: "Downloads")
        for name in ["a", "b", "c"] { try home.file("Downloads/\(name)", bytes: 51_000_000) }
        let simulate: FileRemover.Operation = { _, method in #expect(method == .moveToTrash) }
        let large = LargeFilesModel(home: home.url, usesSpotlight: false, operation: simulate)
        let copies = DuplicateFilesModel(scanner: DuplicateScanner(home: home.url), operation: simulate)
        let projects = ProjectCleanerModel(scanner: ProjectScanner(home: home.url), operation: simulate)
        ReviewLink.connect([large, copies, projects])
        large.filters.minimumSize = .mb50
        large.search()
        copies.scan(in: [folder])
        try await waitUntil { large.phase == .results && copies.phase == .results }
        let group = try #require(copies.groups.first)
        try #require(group.files.count == 3)
        let a = try #require(large.results[group.files[0].id])
        let b = try #require(large.results[group.files[1].id])
        large.toggle(a)
        large.toggle(b)
        copies.toggle(group.files[0], in: group)
        copies.clean()
        try await waitUntil { copies.phase == .results }
        #expect(large.selectedFiles == [b] && large.selectedSize == b.size && large.files.count == 2)
        let pair = try #require(copies.groups.first)
        copies.toggle(pair.files[1], in: pair)
        large.moveSelectionToTrash()
        try await waitUntil { large.phase == .results }
        #expect(copies.groups.isEmpty && copies.selection.isEmpty && copies.selectedSize == 0)
        let c = try #require(large.files.first)
        large.toggle(c)
        projects.reviewLink.publish([c.url.deletingLastPathComponent()])
        #expect(large.files.isEmpty && large.selection.isEmpty && large.selectedSize == 0)
    }

    @Test func largeFilesBlockMountedUnknownAndChangedDiskImages() async throws {
        let home = try Fixture()
        try home.file("Downloads/Archive.DMG", bytes: 51_000_000)
        let dmg = home.url.appending(path: "Downloads/Archive.DMG")
        let images = OSAllocatedUnfairLock(initialState: Optional([dmg]))
        let query: @Sendable () -> [URL]? = { images.withLock { $0 } }
        let model = LargeFilesModel(home: home.url, usesSpotlight: false, attachedImages: query) { _, _ in
            Issue.record("The image was not safe to move")
        }
        model.filters.minimumSize = .mb50
        for status in [InstallerScanner.Availability.attached, .unknown, .available] {
            model.search()
            try await waitUntil { model.phase == .results }
            let file = try #require(model.files.first)
            #expect(file.availability == status && model.selection.isEmpty)
            model.toggle(file)
            #expect(model.selection.isEmpty == (status != .available))
            images.withLock { $0 = status == .attached ? nil : [] }
        }
        images.withLock { $0 = [dmg] }
        model.moveSelectionToTrash()
        try await waitUntil { model.phase == .results }
        #expect(model.removals == 0 && model.issues.values.first == .attached && model.selection.isEmpty)
        images.withLock { $0 = [] }
        model.search()
        try await waitUntil { model.phase == .results }
        let original = try #require(model.files.first)
        model.toggle(original)
        try Data(repeating: 2, count: 51_000_000).write(to: dmg, options: .atomic)
        model.moveSelectionToTrash()
        try await waitUntil { model.phase == .results }
        #expect(model.removals == 0 && model.issues[original.id] == .changed)
    }

    @Test func blockedUninstallDoesNotResetDataAndPartialSuccessHasRecoveryPaths() async throws {
        let home = try Fixture()
        let apps = home.url.appending(path: "Applications")
        let identifier = "example.havus.ux-tests"
        try home.folder("Applications/Demo.app/Contents")
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
        try data.write(to: apps.appending(path: "Demo.app/Contents/Info.plist"))
        try home.file("Library/Application Support/\(identifier)/user-data")
        let attempted = OSAllocatedUnfairLock(initialState: [String]())
        let blockApp = OSAllocatedUnfairLock(initialState: true)
        let model = UninstallerModel(catalog: AppCatalog(searchRoots: [apps]), finder: LeftoverFinder(home: home.url)) {
            url, _ in
            attempted.withLock { $0.append(url.lastPathComponent) }
            if blockApp.withLock({ $0 }) || url.pathExtension != "app" { throw CocoaError(.fileWriteNoPermission) }
        }
        model.loadApps()
        try await waitUntil { !model.isLoadingApps }
        let app = try #require(model.apps.first)
        model.select(app.id)
        try await waitUntil { !model.isLoadingLeftovers }
        try #require(model.selectedLeftovers.count == 1)
        model.removeSelection()
        try await waitUntil { !model.isRemoving }
        #expect(attempted.withLock { $0 } == ["Demo.app"])
        #expect(model.outcome?.appBlocked == true && model.leftovers.count == 1 && model.includesApp)
        blockApp.withLock { $0 = false }
        model.select(app.id)
        try await waitUntil { !model.isLoadingLeftovers }
        model.removeSelection()
        try await waitUntil { !model.isRemoving }
        #expect(model.outcome?.removedApp == true && model.outcome?.failedCount == 1)
        #expect(model.failedLeftovers.map(\.lastPathComponent) == [identifier])
    }

    @Test func explicitResetMovesOnlySelectedDataAndKeepsTheApp() async throws {
        let home = try Fixture()
        let apps = home.url.appending(path: "Applications")
        try home.folder("Applications/Demo.app/Contents")
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "example.havus.reset"], format: .xml, options: 0)
        try data.write(to: apps.appending(path: "Demo.app/Contents/Info.plist"))
        try home.file("Library/Preferences/example.havus.reset.plist")
        let model = UninstallerModel(catalog: AppCatalog(searchRoots: [apps]), finder: LeftoverFinder(home: home.url)) {
            url, method in
            #expect(method == .moveToTrash && url.lastPathComponent == "example.havus.reset.plist")
        }
        model.loadApps()
        try await waitUntil { !model.isLoadingApps }
        let app = try #require(model.apps.first)
        model.select(app.id)
        try await waitUntil { !model.isLoadingLeftovers }
        model.includesApp = false
        try #require(model.canRemove)
        model.removeSelection()
        try await waitUntil { !model.isRemoving }
        #expect(model.selectedAppID == app.id && model.outcome?.removedApp == false)
        #expect(model.outcome?.removedLeftovers == 1 && model.outcome?.appBlocked == false)
    }

    @Test func retryRequiresFreshConfirmationAndNeverRepeatsSuccessfulMoves() async throws {
        let home = try Fixture()
        try home.file("Downloads/A.pkg")
        try home.file("Downloads/B.pkg")
        let attempts = OSAllocatedUnfairLock(initialState: [String]())
        let model = InstallerModel(scanner: InstallerScanner(home: home.url, attachedImages: { [] })) { url, _ in
            let name = url.lastPathComponent
            let first = attempts.withLock { names in
                defer { names.append(name) }
                return !names.contains(name)
            }
            if first && name == "B.pkg" { throw CocoaError(.fileWriteNoPermission) }
        }
        model.setAge(.all)
        model.scan()
        try await waitUntil { model.phase == .results }
        for item in model.items { model.toggle(item) }
        model.clean()
        try await waitUntil { model.phase == .results }
        let skipped = try #require(model.issues.first)
        #expect(skipped.value == .permission && model.selection.isEmpty)
        model.retry(skipped.key)
        #expect(model.selected.map(\.id) == [skipped.key] && attempts.withLock { $0.count } == 2)
        model.clean()
        try await waitUntil { model.phase == .results }
        #expect(attempts.withLock { $0.sorted() } == ["A.pkg", "B.pkg", "B.pkg"])
        #expect(model.issues.isEmpty && model.items.isEmpty)
    }
}
