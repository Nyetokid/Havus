import Foundation
import Testing

@testable import HavusCore

struct BrowserCacheScannerTests {
    private let chrome = "Library/Caches/Google/Chrome"
    private let safari = "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"
    private let stores = "Library/Containers/com.apple.Safari/Data/Library/WebKit/WebsiteDataStore"

    @Test func onlyListsKnownCacheFolders() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let paths: [WebBrowser: String] = [
            .chrome: "\(chrome)/Default/Cache",
            .safari: "\(safari)/WebKitCache",
            .firefox: "Library/Caches/Firefox/Profiles/example.default-release/cache2",
            .edge: "Library/Caches/Microsoft Edge/Profile 3/Cache",
            .brave: "Library/Caches/BraveSoftware/Brave-Browser/Default/Cache",
            .arc: "Library/Caches/Arc/User Data/Profile 12/Cache",
        ]
        try home.makeFile("\(chrome)/Profile abc/Cache/other")
        try home.makeFile("\(chrome)/Default/Storage/other")
        try home.makeFile("Library/Application Support/Google/Chrome/Profile 1/Cache/other")
        try home.makeFile("\(safari)/other")
        for browser in WebBrowser.allCases {
            let path = try #require(paths[browser])
            let file = try home.makeFile("\(path)/image")
            let result = scanner.scan(browser, hasFullDiskAccess: true, excluding: ExclusionList())
            #expect(!result.hasUnreadableLocations)
            #expect(result.items.map(\.url) == [file.deletingLastPathComponent()])
            #expect(result.items.first?.size == DirectorySize.allocatedSize(of: file))
        }
    }

    @Test func safariOffersOnlyTheNetworkCacheInsideIdentifiedStores() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let id = UUID().uuidString.lowercased()
        let store = "\(stores)/\(id)"
        let version = "\(store)/NetworkCache/Version 18"
        let salt = try home.makeFile("\(version)/salt")
        let blob = try home.makeFile("\(version)/Blobs/content")
        let records = try home.makeFolder("\(version)/Records/partition/Resource")
        try FileManager.default.linkItem(at: blob, to: records.appending(path: "body"))
        for path in ["Cookies/file", "CacheStorage/file", "IndexedDB/file", "History.db", "MediaCache/file"] {
            try home.makeFile("\(store)/\(path)")
        }
        try home.makeFile("\(stores)/unknown/NetworkCache/Version 18/salt")
        try home.makeFile("\(stores)/unknown/NetworkCache/Version 18/Records/content")
        let blocked = scanner.scan(.safari, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(blocked.items.isEmpty && blocked.hasUnreadableLocations)
        let result = scanner.scan(.safari, hasFullDiskAccess: true, excluding: ExclusionList())
        #expect(!result.hasUnreadableLocations && !result.hasSkippedData)
        #expect(result.items.map(\.profile) == [id])
        let item = try #require(result.items.first)
        #expect(item.kind == .cache)
        #expect(item.size == DirectorySize.allocatedSize(of: salt) + DirectorySize.allocatedSize(of: blob))
        let excluded = ExclusionList([blob])
        #expect(scanner.scan(.safari, hasFullDiskAccess: true, excluding: excluded).items.isEmpty)
        let recorder = OperationRecorder()
        let operation: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            recorder.record(url)
        }
        #expect(!scanner.moveToTrash(item, excluding: excluded, isRunning: { _ in false }, operation: operation))
        #expect(
            !scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { $0 == .safari }, operation: operation))
        #expect(scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation))
        #expect(recorder.urls == [home.url.appending(path: "\(store)/NetworkCache", directoryHint: .isDirectory)])
    }

    @Test func safariRejectsChangedMixedAndLinkedCachesIndependently() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let version = "\(stores)/\(UUID())/NetworkCache/Version 17"
        try home.makeFile("\(version)/salt")
        try home.makeFile("\(version)/Records/entry")
        let item = try #require(scanner.scan(.safari, hasFullDiskAccess: true, excluding: ExclusionList()).items.first)
        try home.makeFile("\(version)/Records/entry", bytes: 8192)
        let changed = scanner.moveResult(item, excluding: ExclusionList(), isRunning: { _ in false }) { _, _ in
            Issue.record("Moved a changed Safari cache")
        }
        #expect(changed == .changed)
        try home.makeFile("\(version)/Unexpected/file")
        let outside = try home.makeFile("outside")
        for link in [true, false] {
            let other = "\(stores)/\(UUID())/NetworkCache/Version 18"
            try home.makeFile("\(other)/salt")
            let records = try home.makeFolder("\(other)/Records")
            if link {
                try FileManager.default.createSymbolicLink(
                    at: records.appending(path: "entry"), withDestinationURL: outside)
            } else {
                try FileManager.default.linkItem(at: outside, to: records.appending(path: "entry"))
            }
        }
        try home.makeFile("\(stores)/\(UUID())/NetworkCache/Version 18/Records/no-salt")
        try home.makeFile("\(stores)/\(UUID())/NetworkCache/Version 18/salt")
        try home.makeFile("\(safari)/WebKitCache/image")
        let result = scanner.scan(.safari, hasFullDiskAccess: true, excluding: ExclusionList())
        #expect(result.hasSkippedData && !result.hasUnreadableLocations)
        #expect(result.items.map(\.profile) == [nil])
    }

    @Test func skipsProtectedAndUnreadableCaches() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        try home.makeFile("\(safari)/WebKitCache/image")
        let safariResult = scanner.scan(.safari, hasFullDiskAccess: false, excluding: ExclusionList())
        #expect(safariResult.hasUnreadableLocations)
        #expect(safariResult.items.isEmpty)
        let file = try home.makeFile("\(chrome)/Default/Cache/image")
        try home.makeFile("\(chrome)/Profile 1/Cache/image")
        try home.lock(try home.makeFolder("\(chrome)/Profile 1/Cache/locked"))
        let result = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList([file]))
        #expect(result.items.isEmpty)
        #expect(result.hasUnreadableLocations)
        #expect(!scanner.scan(.arc, hasFullDiskAccess: false, excluding: ExclusionList()).hasUnreadableLocations)
    }

    @Test func onlyMovesReviewedCacheAndRechecksRunningAndExcluded() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let file = try home.makeFile("\(chrome)/Default/Cache/image")
        try home.makeFile("\(chrome)/Profile 2/Cache/image")
        let items = scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList()).items
        #expect(items.compactMap(\.profile) == ["Default", "Profile 2"])
        let item = try #require(items.first)
        let recorder = OperationRecorder()
        let operation: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            recorder.record(url)
        }
        #expect(
            !scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { $0 == .chrome }, operation: operation))
        #expect(
            !scanner.moveToTrash(
                item, excluding: ExclusionList([file]), isRunning: { _ in false }, operation: operation))
        #expect(scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation))
        #expect(recorder.urls == [file.deletingLastPathComponent()])
    }

    @Test func rejectsLinkedAndReplacedDirectories() throws {
        let home = try TemporaryHome()
        let scanner = BrowserCacheScanner(home: home.url)
        let profile = try home.makeFolder("\(chrome)/Default")
        try home.makeFile("\(chrome)/Default/Cache/image")
        let item = try #require(scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList()).items.first)
        let old = home.url.appending(path: "old")
        try FileManager.default.moveItem(at: profile, to: old)
        try FileManager.default.createSymbolicLink(at: profile, withDestinationURL: old)
        let recorder = OperationRecorder()
        let operation: FileRemover.Operation = { url, _ in recorder.record(url) }
        #expect(scanner.scan(.chrome, hasFullDiskAccess: false, excluding: ExclusionList()).items.isEmpty)
        #expect(!scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation))
        try FileManager.default.moveItem(at: profile, to: home.url.appending(path: "link"))
        try home.makeFile("\(chrome)/Default/Cache/new")
        #expect(!scanner.moveToTrash(item, excluding: ExclusionList(), isRunning: { _ in false }, operation: operation))
        #expect(recorder.urls.isEmpty)
    }

    @Test func systemJunkCannotSelectBrowserCaches() throws {
        let home = try TemporaryHome()
        for name in ["Google", "firefox", "Arc", "Microsoft Edge", "BraveSoftware", "com.apple.Safari", "other"] {
            try home.makeFile("Library/Caches/\(name)/file")
        }
        let scanner = JunkScanner(home: home.url)
        let rule = try #require(scanner.rules.first { $0.id == .userCaches })
        #expect(scanner.scan(rule).items.map(\.name) == ["other"])
    }
}
