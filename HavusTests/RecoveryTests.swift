import AppKit
import HavusCore
import SwiftUI
import Testing
import os

@testable import Havus

extension CleanupStateTests {
    @Test func retryingOneJunkItemKeepsOtherFailuresAvailable() async throws {
        let home = try Fixture()
        for folder in ["Caches", "Logs"] { try home.file("Library/\(folder)/example.log") }
        try home.file("Library/Logs/success.log")
        let attempts = OSAllocatedUnfairLock(initialState: [URL: Int]())
        let model = JunkCleanerModel(group: .system, scanner: JunkScanner(home: home.url)) { url, method in
            #expect(method == .moveToTrash)
            let first = attempts.withLock {
                $0[url, default: 0] += 1
                return $0[url] == 1
            }
            if first && url.lastPathComponent == "example.log" { throw CocoaError(.fileWriteNoPermission) }
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        try #require(model.review.moveCount == 3)
        model.clean()
        try await waitUntil { model.phase == .results }
        let failed = model.issues.keys.sorted { $0.path < $1.path }
        try #require(failed.count == 2 && model.lastCleanup?.trashedCount == 1)
        for url in failed {
            try #require(model.issues[url] == .permission)
            model.retry(url)
            #expect(model.selectedFailureIDs == [url] && model.review.moveCount == 1)
            #expect(attempts.withLock { $0[url] } == 1)
            model.clean()
            try await waitUntil { model.phase == .results }
            #expect(model.issues[url] == nil && model.selection.isEmpty)
            #expect(model.lastCleanup?.failedCount == 0 && model.lastCleanup?.trashedCount == 1)
        }
        #expect(attempts.withLock { $0.values.sorted() } == [1, 2, 2])
        #expect(!model.hasItems && model.issues.isEmpty)
    }

    @Test func dismissingTrashFailureDoesNotHideRecoveryOnDeveloperJunk() async throws {
        let home = try Fixture()
        try home.file(".Trash/document")
        let model = JunkCleanerModel(group: .developer, scanner: JunkScanner(home: home.url)) { _, method in
            #expect(method == .deletePermanently)
            throw CocoaError(.fileWriteNoPermission)
        }
        model.scan()
        try await waitUntil { model.phase == .results }
        let preview = await model.scanTrashForReview()
        model.emptyTrash(try #require(preview))
        try await waitUntil { model.phase == .results }
        #expect(model.lastCleanup?.hasWarning == true && model.visibleResults.isEmpty)
        model.lastCleanup = nil
        #expect(!model.showsCleanState)
        let skipped = try #require(model.issues.first)
        #expect(skipped.value == .needsReview)
        model.retry(skipped.key)
        #expect(model.selection.isEmpty && model.removals == 0)
        model.scan()
        try await waitUntil { model.phase == .results }
        #expect(model.showsCleanState && model.issues.isEmpty)
    }

    @Test func skippedRowsDistinguishPathsAndFitBothLanguages() throws {
        let urls = ["Archive", "Current"].map {
            URL(filePath: "/Example/Development/Projects/\($0)/Build/Library/Caches/Long Project Name/report.log")
        }
        let retry: (URL) -> Void = { _ in Issue.record("Displaying a row must not select it") }
        let rows = urls.map { SkippedItemRow(url: $0, issue: .permission, selected: false, retry: retry) }
        for language in ["id", "en"] {
            let locale = Locale(identifier: language)
            for row in rows {
                var label = row.retryLabel
                label.locale = locale
                #expect(String(localized: label).contains(Format.path(row.url)))
            }
            for scheme in [ColorScheme.light, .dark] {
                let content = VStack(alignment: .leading) {
                    rows[0]
                    SkippedItemRow(url: urls[1], issue: .failed, selected: true, retry: retry)
                    SkippedItemRow(
                        url: URL(filePath: "/Example/Trash/document"), issue: .needsReview, selected: false,
                        retry: retry)
                }
                .padding().background(.background).environment(\.locale, locale).environment(\.colorScheme, scheme)
                let host = NSHostingController(rootView: content)
                let proposed = CGSize(width: 540, height: 400)
                let size = host.sizeThatFits(in: proposed)
                #expect(size.width > 0 && size.width <= proposed.width)
                #expect(size.height > 0 && size.height <= proposed.height)
            }
        }
    }
}
