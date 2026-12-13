import Foundation
import Testing

@testable import HavusCore

struct BrowserCacheScannerTests {
    private let chrome = "Library/Caches/Google/Chrome"
    private let safari = "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"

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
