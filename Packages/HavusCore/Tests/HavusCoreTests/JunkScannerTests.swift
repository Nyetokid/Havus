import Foundation
import Testing

@testable import HavusCore

struct JunkScannerTests {
    private func rule(_ id: JunkRule.ID) throws -> JunkRule {
        try #require(JunkRule.catalog.first { $0.id == id })
    }

    @Test func listsEachChildSortedBySize() throws {
        let home = try TemporaryHome()
        try home.makeFile("Library/Caches/com.example.small/blob", bytes: 10_000)
        try home.makeFile("Library/Caches/com.example.big/blob", bytes: 200_000)
        try home.makeFile("Library/Caches/.DS_Store", bytes: 10)

        let result = JunkScanner(home: home.url).scan(try rule(.userCaches))

        #expect(result.status == .ok)
        #expect(result.items.map(\.name) == ["com.example.big", "com.example.small"])
        #expect(result.items[0].size >= 200_000)
        #expect(result.items[0].removalTargets == [result.items[0].url])
        #expect(result.items[0].size(of: [result.items[0].url]) == result.items[0].size)
    }

    @Test func leavesFoldersClaimedByAnotherRuleToThatRule() throws {
        let home = try TemporaryHome()
        try home.makeFile("Library/Caches/Homebrew/downloads/package.tar.gz", bytes: 50_000)
        try home.makeFile("Library/Caches/com.example.app/cache.db", bytes: 50_000)
        let scanner = JunkScanner(home: home.url)

        let caches = scanner.scan(try rule(.userCaches))
        let homebrew = scanner.scan(try rule(.homebrewCache))

        #expect(caches.items.map(\.name) == ["com.example.app"])
        #expect(homebrew.items.count == 1)
        #expect(homebrew.items[0].removalTargets.map(\.lastPathComponent) == ["downloads"])
    }

    @Test func knowsTheSizeOfEachRemovalTarget() throws {
        let home = try TemporaryHome()
        try home.makeFile("Library/Caches/Homebrew/downloads/package.tar.gz", bytes: 100_000)
        try home.makeFile("Library/Caches/Homebrew/api/formula.json", bytes: 10_000)

        let item = try #require(JunkScanner(home: home.url).scan(try rule(.homebrewCache)).items.first)
        let downloads = try #require(item.removalTargets.first { $0.lastPathComponent == "downloads" })

        // A cleanup that removes only some of them counts only those.
        #expect(item.size(of: [downloads]) >= 100_000)
        #expect(item.size(of: [downloads]) < item.size)
        #expect(item.size(of: item.removalTargets) == item.size)
        #expect(item.size(of: []) == 0)
    }

    @Test func partialCleanupKeepsOnlyReviewedTargetsAndTheirSizes() throws {
        let home = try TemporaryHome()
        try home.makeFile(".Trash/first")
        try home.makeFile(".Trash/locked", bytes: 50_000)
        let result = JunkScanner(home: home.url).scan(try rule(.trash))
        let item = try #require(result.items.first)
        let first = try #require(item.removalTargets.first { $0.lastPathComponent == "first" })
        let locked = try #require(item.removalTargets.first { $0.lastPathComponent == "locked" })
        try home.makeFile(".Trash/addedAfterReview")
        let remaining = result.removing([first])
        #expect(remaining.items.first?.removalTargets == [locked])
        #expect(remaining.totalSize == item.size(of: [locked]))
        #expect(remaining.items.first?.size(of: [first]) == 0)
        #expect(remaining.removing([locked]).items.isEmpty)
    }

    @Test func cleanupKeepsOtherRowsAndTheirOrder() throws {
        let home = try TemporaryHome()
        for name in ["one", "two", "three"] { try home.makeFile("Library/Caches/\(name)/data") }
        let result = JunkScanner(home: home.url).scan(try rule(.userCaches))
        let first = try #require(result.items.first)
        #expect(result.removing([first.url]).items == Array(result.items.dropFirst()))
        #expect(result.removing([]).items == result.items)
    }

    @Test func skipsExcludedNames() throws {
        let home = try TemporaryHome()
        try home.makeFile("Library/Caches/CloudKit/state.db", bytes: 50_000)

        #expect(JunkScanner(home: home.url).scan(try rule(.userCaches)).items.isEmpty)
    }

    @Test func flagsItemsOfRunningApps() throws {
        let home = try TemporaryHome()
        try home.makeFile("Library/Caches/com.example.running/cache.db")
        try home.makeFile("Library/Caches/com.example.idle/cache.db")

        let result = JunkScanner(home: home.url).scan(try rule(.userCaches), inUseNames: ["com.example.running"])
        let inUse = Dictionary(uniqueKeysWithValues: result.items.map { ($0.name, $0.isInUse) })

        #expect(inUse == ["com.example.running": true, "com.example.idle": false])
    }

    @Test func omitsPartlyReadableCachesWithoutReportingACleanScan() throws {
        let home = try TemporaryHome()
        let scanner = JunkScanner(home: home.url)
        let caches = try rule(.userCaches)
        let hidden = try home.makeFile("Library/Caches/partial/locked/data")
        try home.lock(hidden.deletingLastPathComponent())
        let unreadable = scanner.scan(caches)
        #expect(!unreadable.isComplete)
        #expect(unreadable.items.isEmpty)

        try home.makeFile("Library/Caches/partial/readable")
        try home.makeFile("Library/Caches/other/data")
        let mixed = scanner.scan(caches)
        #expect(mixed.status == .partial)
        #expect(mixed.items.map(\.name) == ["other"])
        #expect(!mixed.removing(Set(mixed.items.map(\.url))).isComplete)
    }

    @Test func groupedTargetsNeverIncludeAnUnreadableTree() throws {
        let home = try TemporaryHome()
        let scanner = JunkScanner(home: home.url)
        for id in [JunkRule.ID.homebrewCache, .trash] {
            let group = try rule(id)
            let hidden = try home.makeFile("\(group.relativePath)/partial/locked/data")
            try home.makeFile("\(group.relativePath)/partial/readable")
            try home.lock(hidden.deletingLastPathComponent())
            #expect(scanner.scan(group).items.isEmpty)
            let visible = try home.makeFile("\(group.relativePath)/visible")
            let result = scanner.scan(group)
            #expect(!result.isComplete)
            #expect(result.items.first?.removalTargets.map(\.lastPathComponent) == ["visible"])
            #expect(result.totalSize == DirectorySize.allocatedSize(of: visible))
        }
    }

    @Test func trashCountsEmptyFoldersEvenWithoutAllocatedBytes() throws {
        let home = try TemporaryHome()
        let scanner = JunkScanner(home: home.url)
        let trash = try rule(.trash)
        try home.makeFolder(".Trash")
        #expect(scanner.scan(trash).items.isEmpty)
        let folder = try home.makeFolder(".Trash/empty")
        let result = scanner.scan(trash)
        #expect(result.totalSize == 0)
        let item = try #require(result.items.first)
        #expect(item.removalTargets.map(\.lastPathComponent) == ["empty"])
        #expect(result.removing(Set(item.removalTargets)).items.isEmpty)
        #expect(scanner.scan(trash, excluding: ExclusionList([folder])).items.isEmpty)
    }

    @Test func reportsMissingLocations() throws {
        let home = try TemporaryHome()

        let result = JunkScanner(home: home.url).scan(try rule(.xcodeDerivedData))

        #expect(result.status == .notFound)
        #expect(result.items.isEmpty)
    }

    @Test func catalogIsCompleteAndConservative() {
        let ids = JunkRule.catalog.map(\.id)
        #expect(Set(ids).count == ids.count, "Rule IDs must be unique")
        #expect(Set(ids) == Set(JunkRule.ID.allCases), "Every rule ID needs exactly one rule")

        for rule in JunkRule.catalog {
            #expect(!rule.relativePath.hasPrefix("/"), "\(rule.id) must stay inside the home folder")
            #expect(!rule.relativePath.contains(".."), "\(rule.id) must not climb out of the home folder")
        }
        // Only the Trash itself is ever deleted permanently.
        #expect(JunkRule.catalog.filter { $0.removal == .deletePermanently }.map(\.id) == [.trash])
    }
}
