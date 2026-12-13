import Foundation
import Testing

@testable import HavusCore

struct InstallerScannerTests {
    @Test func onlyTopLevelLocalFilesAreCandidates() throws {
        let home = try TemporaryHome()
        for name in ["one.DMG", "two.pkg", "three.MpKg", "four.xip", "notes.zip", ".hidden.dmg", "sub/app.pkg"] {
            try home.makeFile("Downloads/\(name)")
        }
        try home.makeFolder("Downloads/bundle.mpkg")
        try home.makeFile("Downloads/empty.dmg", bytes: 0)
        let outside = try home.makeFile("Documents/outside.dmg")
        try FileManager.default.createSymbolicLink(
            at: home.url.appending(path: "Downloads/link.dmg"), withDestinationURL: outside)
        try FileManager.default.linkItem(at: outside, to: home.url.appending(path: "Downloads/hardlink.pkg"))
        let scanner = InstallerScanner(home: home.url, attachedImages: { [] })
        let result = scanner.scan()
        #expect(!result.incomplete)
        #expect(Set(result.items.map(\.url.lastPathComponent)) == ["one.DMG", "two.pkg", "three.MpKg", "four.xip"])
        #expect(result.items.allSatisfy { $0.availability == .available })
    }

    @Test func redirectedDownloadsIsNotScannedOrCleaned() throws {
        let home = try TemporaryHome()
        try home.makeFile("Downloads/file.pkg")
        let scanner = InstallerScanner(home: home.url, attachedImages: { [] })
        let item = try #require(scanner.scan().items.first)
        let downloads = home.url.appending(path: "Downloads")
        let renamed = home.url.appending(path: "Other")
        try FileManager.default.moveItem(at: downloads, to: renamed)
        try FileManager.default.createSymbolicLink(at: downloads, withDestinationURL: renamed)
        let result = scanner.scan()
        #expect(result.incomplete && result.items.isEmpty)
        let moved = scanner.moveToTrash(item, excluding: ExclusionList()) { _, _ in
            Issue.record("Downloads was replaced by a link")
        }
        #expect(!moved)
    }

    @Test func skipsAttachedAndUnknownImagesEvenIfTheyChangeAfterScanning() throws {
        let home = try TemporaryHome()
        let image = try home.makeFile("Downloads/Personal Archive.dmg")
        let scanner = InstallerScanner(home: home.url, attachedImages: { [] })
        let original = try #require(scanner.scan().items.first)
        let attached = InstallerScanner(home: home.url, attachedImages: { [image] })
        let unknown = InstallerScanner(home: home.url, attachedImages: { nil })
        let unavailable = try #require(attached.scan().items.first)
        #expect(unavailable.availability == .attached)
        #expect(unknown.scan().items.first?.availability == .unknown)
        let reject: FileRemover.Operation = { _, _ in Issue.record("Unexpected disk image removal") }
        let list = ExclusionList()
        #expect(!attached.moveToTrash(original, excluding: list, operation: reject))
        #expect(!unknown.moveToTrash(original, excluding: list, operation: reject))
        #expect(!scanner.moveToTrash(unavailable, excluding: list, operation: reject))
    }

    @Test func onlyUnchangedReviewedFilesCanMoveToTrash() throws {
        let home = try TemporaryHome()
        let file = try home.makeFile("Downloads/Tool.pkg")
        let scanner = InstallerScanner(home: home.url, attachedImages: { nil })
        let item = try #require(scanner.scan().items.first)
        let list = ExclusionList([file])
        #expect(scanner.scan(excluding: list).items.isEmpty)
        let recorder = OperationRecorder()
        let record: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            recorder.record(url)
        }
        #expect(!scanner.moveToTrash(item, excluding: list, operation: record))
        #expect(scanner.moveToTrash(item, excluding: ExclusionList(), operation: record))
        try Data(repeating: 3, count: 16_384).write(to: file)
        #expect(!scanner.moveToTrash(item, excluding: ExclusionList(), operation: record))
        let updated = try #require(scanner.scan().items.first)
        try Data(repeating: 4, count: 16_384).write(to: file, options: .atomic)
        #expect(!scanner.moveToTrash(updated, excluding: ExclusionList(), operation: record))
        #expect(recorder.urls == [item.url])
    }

    @Test func malformedImageListsAreNotConsideredEmpty() throws {
        func plist(_ images: [[String: String]]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["images": images], format: .xml, options: 0)
        }
        #expect(InstallerScanner.imagePaths(in: Data()) == nil)
        #expect(InstallerScanner.imagePaths(in: try plist([])) == [])
        #expect(InstallerScanner.imagePaths(in: try plist([[:]])) == nil)
        let image = ["image-path": "/example/Test.dmg"]
        #expect(InstallerScanner.imagePaths(in: try plist([image]))?.first?.lastPathComponent == "Test.dmg")
        #expect(InstallerScanner.imagePaths(in: try plist([image, ["image-path": "relative"]])) == nil)
    }
}
