import Foundation
import Testing

@testable import HavusCore

struct FileRemoverTests {
    @Test func blockedURLsNeverReachTheFileSystem() async throws {
        let home = try TemporaryHome()
        let caches = try home.makeFolder("Library/Caches")
        let inside = try home.makeFile("Library/Caches/com.example.app/cache.db")
        let outside = try home.makeFile("Documents/important.txt")
        let report = await confirmation("Only the file inside the cache reaches the operation") { moved in
            let remover = FileRemover(pathGuard: PathGuard(home: home.url)) { url, method in
                #expect(url == inside && method == .moveToTrash)
                moved()
            }
            return remover.remove([inside, outside], method: .moveToTrash, allowedRoots: [caches])
        }

        #expect(report.removed == [inside])
        #expect(report.failures.map(\.reason) == [.blocked(.outsideAllowedRoots)])
    }

    @Test func passesTheRequestedMethodThrough() async throws {
        let home = try TemporaryHome()
        let trash = try home.makeFolder(".Trash")
        let file = try home.makeFile(".Trash/old.zip")
        let report = await confirmation("The reviewed file is passed for permanent deletion once") { deleted in
            let remover = FileRemover(pathGuard: PathGuard(home: home.url)) { url, method in
                #expect(url == file && method == .deletePermanently)
                deleted()
            }
            return remover.remove([file], method: .deletePermanently, allowedRoots: [trash])
        }

        #expect(report.removed == [file])
        #expect(report.failures.isEmpty)
    }

    @Test func deletesPermanentlyWithTheDefaultOperation() throws {
        let home = try TemporaryHome()
        let trash = try home.makeFolder(".Trash")
        let file = try home.makeFile(".Trash/old.zip")

        let report = FileRemover(pathGuard: PathGuard(home: home.url))
            .remove([file], method: .deletePermanently, allowedRoots: [trash])

        #expect(report.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func reportsMissingFiles() throws {
        let home = try TemporaryHome()
        let trash = try home.makeFolder(".Trash")

        let report = FileRemover(pathGuard: PathGuard(home: home.url))
            .remove([trash.appending(path: "gone.txt")], method: .deletePermanently, allowedRoots: [trash])

        #expect(report.removed.isEmpty)
        #expect(report.failures.map(\.reason) == [.notFound])
    }
}
