import Foundation
import Testing

@testable import HavusCore

struct DuplicateScannerTests {
    @Test func fullContentMattersAcrossNamesRootsAndChunkBoundaries() throws {
        let home = try TemporaryHome()
        let a = try home.makeFile("One/movie.mp4", bytes: 1_100_000)
        let b = try home.makeFile("Two/renamed.bin", bytes: 1_100_000)
        let other = try home.makeFile("Two/sub/movie.mp4", bytes: 1_100_000)
        let handle = try FileHandle(forWritingTo: other)
        try handle.seek(toOffset: 1_099_999)
        try handle.write(contentsOf: Data([0]))
        try handle.close()
        let first = a.deletingLastPathComponent()
        let second = b.deletingLastPathComponent()
        let result = DuplicateScanner(home: home.url).scan(in: [
            first, second, second, other.deletingLastPathComponent(),
        ])
        #expect(!result.incomplete)
        try #require(result.groups.count == 1)
        #expect(result.groups[0].files.map(\.url.lastPathComponent) == ["movie.mp4", "renamed.bin"])
        #expect(result.groups[0].size == 1_100_000)
    }

    @Test func ignoresEmptyFilesHiddenDataPackagesLinksAndProtectedLocations() throws {
        let home = try TemporaryHome()
        let folder = try home.makeFolder("Files")
        try home.makeFile("Files/a")
        try home.makeFile("Files/b")
        let hard = try home.makeFile("Files/hard")
        try FileManager.default.linkItem(at: hard, to: folder.appending(path: "hard2"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "linked"), withDestinationURL: hard)
        try home.makeFile("Files/empty1", bytes: 0)
        try home.makeFile("Files/empty2", bytes: 0)
        for path in [
            "Files/.hidden", "Files/Test.app/Contents/file", "Files/.hiddenFolder/file", "Files/disk.dmg",
            "Files/node_modules/module", "Files/src/.git/config", "Files/src/code", "Library/other", "Outside/photo",
        ] { try home.makeFile(path) }
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "redirect"), withDestinationURL: home.url.appending(path: "Outside"))
        let scanner = DuplicateScanner(home: home.url)
        let result = scanner.scan(in: [folder])
        #expect(result.groups.flatMap(\.files).map(\.url.lastPathComponent) == ["a", "b"])
        for path in ["Files/Test.app/Contents", "Files/redirect", "Library", "Files/src"] {
            let blocked = scanner.scan(in: [home.url.appending(path: path)])
            #expect(blocked.incomplete && blocked.groups.isEmpty)
        }
        #expect(scanner.scan(in: [home.url]).incomplete)
    }

    @Test func reviewRequiresASeparateUnselectedCopyAndOnlyMovesToTrash() throws {
        let home = try TemporaryHome()
        let folder = try home.makeFolder("Files")
        for name in ["A", "B", "C"] { try home.makeFile("Files/\(name)") }
        let scanner = DuplicateScanner(home: home.url)
        let group = try #require(scanner.scan(in: [folder]).groups.first)
        #expect(group.review(Set(group.files.map(\.id))).isEmpty)
        #expect(group.review([]).isEmpty)
        let moves = group.review(Set(group.files.prefix(2).map(\.id)))
        try #require(moves.count == 2)
        let recorder = OperationRecorder()
        for move in moves {
            #expect(move.kept.url.lastPathComponent == "C")
            let success = scanner.moveToTrash(move, excluding: ExclusionList()) { url, method in
                #expect(method == .moveToTrash)
                recorder.record(url)
            }
            #expect(success)
        }
        #expect(recorder.urls.map(\.lastPathComponent) == ["A", "B"])
    }

    @Test func protectsChangedOrMissingCopiesAndNewExclusions() throws {
        let home = try TemporaryHome()
        let folder = try home.makeFolder("Files")
        for name in ["A", "B"] { try home.makeFile("Files/\(name)") }
        let scanner = DuplicateScanner(home: home.url)
        let group = try #require(scanner.scan(in: [folder]).groups.first)
        let move = try #require(group.review([group.id]).first)
        let reverse = try #require(group.review([move.kept.id]).first)
        let reject: FileRemover.Operation = { _, _ in Issue.record("Unverified duplicate moved") }
        for file in group.files {
            let list = ExclusionList([file.url])
            #expect(scanner.scan(in: [folder], excluding: list).groups.isEmpty)
            #expect(!scanner.moveToTrash(move, excluding: list, operation: reject))
        }
        try Data(repeating: 0xA5, count: 4096).write(to: move.kept.url, options: .atomic)
        #expect(!scanner.moveToTrash(move, excluding: ExclusionList(), operation: reject))
        #expect(!scanner.moveToTrash(reverse, excluding: ExclusionList(), operation: reject))
        let fresh = try #require(scanner.scan(in: [folder]).groups.first)
        let plan = try #require(fresh.review([fresh.id]).first)
        try FileManager.default.moveItem(at: plan.kept.url, to: folder.appending(path: "renamed"))
        #expect(!scanner.moveToTrash(plan, excluding: ExclusionList(), operation: reject))
    }

    @Test func rejectsRootsOutsideHomeAndReportsUnreadableSubfolders() throws {
        let home = try TemporaryHome()
        let other = try TemporaryHome()
        let folder = try home.makeFolder("Files")
        let locked = try home.makeFolder("Files/locked")
        try home.makeFile("Files/locked/a")
        try home.lock(locked)
        let scanner = DuplicateScanner(home: home.url)
        #expect(scanner.scan(in: [other.url]).incomplete)
        #expect(scanner.scan(in: [folder]).incomplete)
    }
}
