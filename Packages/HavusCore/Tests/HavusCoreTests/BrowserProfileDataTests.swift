import Foundation
import Testing

@testable import HavusCore

struct BrowserProfileDataTests {
    private let chrome = "Library/Application Support/Google/Chrome/Default"
    private let site = "IndexedDB/https_example.test_0.indexeddb.leveldb"
    private let firefoxProfile = "Library/Application Support/Firefox/Profiles/test.default"

    @Test func profileDataIsIndependentOfCachesAndLimitedToKnownStores() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let folders: [WebBrowser: String] = [
            .chrome: "Google/Chrome", .edge: "Microsoft Edge", .brave: "BraveSoftware/Brave-Browser",
            .arc: "Arc/User Data",
        ]
        for (browser, folder) in folders {
            let root = "Library/Application Support/\(folder)"
            let profile = "\(root)/Profile 4"
            for path in [
                "Preferences", "Bookmarks", "Login Data", "Web Data", "Extensions/file", "Local Storage/file",
                "Cache/file", "formhistory.sqlite",
            ] {
                try home.makeFile("\(profile)/\(path)")
            }
            try home.makeFile("\(root)/Default/History")  // No profile marker.
            try home.makeFile("\(root)/Other/Preferences")
            try home.makeFile("\(root)/Other/History")
            let history = try home.makeFile("\(profile)/History")
            let cookies = try home.makeFile("\(profile)/Network/Cookies")
            try home.makeFile("\(profile)/\(site)/CURRENT")
            try home.makeFile("\(profile)/IndexedDB/https_example.test_0.indexeddb.blob/1/00/01")
            let store = home.url.appending(path: "\(profile)/IndexedDB", directoryHint: .isDirectory)
            let result = scanner.scan(browser, hasFullDiskAccess: false, excluding: ExclusionList())
            #expect(!result.hasUnreadableLocations && !result.hasSkippedData)
            #expect(result.items.map(\.kind) == [.history, .cookies, .siteData])
            #expect(result.items.allSatisfy { $0.profile == "Profile 4" && $0.size > 0 })
            let recorder = OperationRecorder()
            for item in result.items {
                let outcome = scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }) {
                    url, method in
                    #expect(method == .moveToTrash)
                    recorder.record(url)
                }
                #expect(outcome == .moved)
            }
            #expect(recorder.urls == [history, cookies, store])
        }
    }

    @Test func leavesSharedDatabasesAlone() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let firefox = "Library/Application Support/Firefox/Profiles/example.default-release"
        for path in ["prefs.js", "places.sqlite", "storage/default/https+++example.test/db", "logins.json", "History"] {
            try home.makeFile("\(firefox)/\(path)")
        }
        let cookies = try home.makeFile("\(firefox)/cookies.sqlite")
        let forms = try home.makeFile("\(firefox)/formhistory.sqlite")
        try home.makeFile("Library/Application Support/Firefox/Profiles/unmarked/formhistory.sqlite")
        try home.makeFile("Library/Safari/History.db")
        try home.makeFile("Library/Application Support/com.apple.Safari/Default/History")
        let items = scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList()).items
        #expect(items.map(\.url) == [forms, cookies])
        #expect(items.map(\.kind) == [.formHistory, .cookies])
        #expect(scanner.scan(.safari, hasFullDiskAccess: true, excluding: ExclusionList()).items.isEmpty)
    }

    @Test func firefoxFormHistoryMustStillBeSafeAtConfirmation() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let profile = "Library/Application Support/Firefox/Profiles/work.default"
        try home.makeFile("\(profile)/prefs.js")
        let file = try home.makeFile("\(profile)/formhistory.sqlite")
        let item = try #require(
            scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList()).items.first)
        let operation: FileRemover.Operation = { _, _ in Issue.record("Moved blocked form history") }
        let list = ExclusionList([file])
        #expect(scanner.scan(.firefox, hasFullDiskAccess: false, excluding: list).items.isEmpty)
        #expect(scanner.moveResult(item, excluding: list, isRunning: { _ in false }, operation: operation) == .blocked)
        #expect(
            scanner.moveResult(item, excluding: ExclusionList(), isRunning: { $0 == .firefox }, operation: operation)
                == .running)
        try home.makeFile("\(profile)/formhistory.sqlite-wal")
        let result = scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(result.hasSkippedData && result.items.isEmpty)
        #expect(
            scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation)
                == .changed)
    }

    @Test func emptyCookieWALStaysInFirefoxWhenMovingTheReviewedDatabase() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(firefoxProfile)/prefs.js")
        let cookies = try home.makeFile("\(firefoxProfile)/cookies.sqlite")
        let wal = try home.makeFile("\(firefoxProfile)/cookies.sqlite-wal", bytes: 0)
        let result = scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(!result.hasSkippedData && !result.hasUnreadableLocations)
        #expect(result.items.map(\.kind) == [.cookies])
        let item = try #require(result.items.first)
        let recorder = OperationRecorder()
        let operation: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            recorder.record(url)
        }
        #expect(
            scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in true }, operation: operation)
                == .running)
        #expect(
            scanner.moveResult(
                item, excluding: ExclusionList([cookies]), isRunning: { _ in false }, operation: operation) == .blocked)
        #expect(
            scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation)
                == .moved)
        #expect(recorder.urls == [cookies])
        #expect(FileManager.default.fileExists(atPath: wal.path))
    }

    @Test(arguments: ["grow", "replace", "remove", "shm", "journal", "hardlink", "symlink"])
    func rechecksEmptyFirefoxCookieWAL(_ change: String) throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(firefoxProfile)/prefs.js")
        let path = "\(firefoxProfile)/cookies.sqlite"
        try home.makeFile(path)
        let wal = try home.makeFile(path + "-wal", bytes: 0)
        let item = try #require(
            scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList()).items.first)
        let other = home.url.appending(path: "other")
        switch change {
        case "grow": try home.makeFile(path + "-wal", bytes: 1)
        case "replace", "remove", "symlink":
            try FileManager.default.moveItem(at: wal, to: other)
            if change == "replace" { try home.makeFile(path + "-wal", bytes: 0) }
            if change == "symlink" { try FileManager.default.createSymbolicLink(at: wal, withDestinationURL: other) }
        case "hardlink": try FileManager.default.linkItem(at: wal, to: other)
        default: try home.makeFile(path + "-" + change, bytes: 0)
        }
        let outcome = scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }) { _, _ in
            Issue.record("Moved cookies after a change to the WAL or its companions")
        }
        #expect(outcome == .changed)
        let result = scanner.scan(.firefox, hasFullDiskAccess: false, excluding: ExclusionList())
        if change == "remove" || change == "replace" {
            #expect(result.items.map(\.kind) == [.cookies])
        } else {
            #expect(result.items.isEmpty && result.hasSkippedData)
        }
    }

    @Test func emptyWALDoesNotQualifyOtherStores() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(firefoxProfile)/prefs.js")
        try home.makeFile("\(chrome)/Preferences")
        for path in ["\(firefoxProfile)/formhistory.sqlite", "\(chrome)/Cookies", "\(chrome)/History"] {
            try home.makeFile(path)
            try home.makeFile(path + "-wal", bytes: 0)
        }
        for browser in [WebBrowser.firefox, .chrome] {
            let result = scanner.scan(browser, hasFullDiskAccess: false, excluding: ExclusionList())
            #expect(result.items.isEmpty && result.hasSkippedData)
        }
    }

    @Test(arguments: ["-wal", "-shm", "-journal"])
    func neverSplitsSQLiteFiles(_ suffix: String) throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(chrome)/Preferences")
        try home.makeFile("\(chrome)/History")
        try home.makeFile("\(chrome)/Cookies")
        try home.makeFile("\(chrome)/Cookies-journal", bytes: 0)
        let history = try #require(
            scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList()).items.first)
        try home.makeFile("\(chrome)/History\(suffix)")
        let result = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(result.items.map(\.kind) == [.cookies])
        #expect(result.hasSkippedData)
        let outcome = scanner.moveResult(history, excluding: ExclusionList(), isRunning: { _ in false }) { _, _ in
            Issue.record("Moved a database without its sidecar")
        }
        #expect(outcome == .changed)
    }

    @Test func rechecksIdentityChildrenExclusionsAndRunningState() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(chrome)/Preferences")
        try home.makeFile("\(chrome)/History")
        try home.makeFile("\(chrome)/Cookies")
        let file = try home.makeFile("\(chrome)/\(site)/000001.ldb")
        let items = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList()).items
        try #require(items.map(\.kind) == [.history, .cookies, .siteData])
        let operation: FileRemover.Operation = { _, _ in Issue.record("Moved a blocked item") }
        let list = ExclusionList([file])
        #expect(
            scanner.scan(.chrome, hasFullDiskAccess: false, excluding: list).items.map(\.kind) == [.history, .cookies])
        #expect(
            scanner.moveResult(items[2], excluding: list, isRunning: { _ in false }, operation: operation) == .blocked)
        for item in items {
            #expect(
                scanner.moveResult(item, excluding: ExclusionList(), isRunning: { $0 == .chrome }, operation: operation)
                    == .running)
        }
        try home.makeFile("\(chrome)/History", bytes: 8192)
        try home.makeFile("\(chrome)/Network/Cookies")  // Ambiguous migration.
        try home.makeFile("\(chrome)/\(site)/000001.ldb", bytes: 8192)
        for item in items {
            #expect(
                scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation)
                    == .changed)
        }
    }

    @Test func skipsLinksMixedOriginsAndUnreadableData() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(chrome)/Preferences")
        let other = try home.makeFile("other")
        try FileManager.default.createSymbolicLink(
            at: home.url.appending(path: "\(chrome)/History"), withDestinationURL: other)
        try FileManager.default.linkItem(at: other, to: home.url.appending(path: "\(chrome)/Cookies"))
        try home.makeFile("\(chrome)/\(site)/CURRENT")
        try home.makeFile("\(chrome)/IndexedDB/chrome-extension_example_0.indexeddb.leveldb/CURRENT")
        let result = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(result.hasSkippedData && result.items.isEmpty)
        let second = "Library/Application Support/Google/Chrome/Profile 2"
        try home.makeFile("\(second)/Preferences")
        try home.lock(try home.makeFolder("\(second)/\(site)"))
        let partial = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(partial.hasUnreadableLocations && partial.items.isEmpty)
    }
}
