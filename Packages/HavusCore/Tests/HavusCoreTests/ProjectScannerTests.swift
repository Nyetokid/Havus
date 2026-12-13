import Foundation
import Testing

@testable import HavusCore

struct ProjectScannerTests {
    private func scanner(_ home: TemporaryHome) -> ProjectScanner {
        let later = Date(timeIntervalSinceNow: 10 * 86_400)
        return ProjectScanner(home: home.url, now: { later })
    }

    private func npm(_ home: TemporaryHome, _ name: String = "Projects/app") throws -> URL {
        for path in ["package.json", "package-lock.json", "node_modules/a/index.js", "node_modules/.package-lock.json"]
        {
            try home.makeFile("\(name)/\(path)")
        }
        return home.url.appending(path: name, directoryHint: .isDirectory)
    }

    @Test func requiresToolEvidenceAndScopesGeneratedDirectories() throws {
        let home = try TemporaryHome()
        let root = try home.makeFolder("Projects")
        _ = try npm(home)
        for path in [
            "app/.next/build-manifest.json", "app/.next/cache/data", "app/.next/standalone/app.js",
            "tool/Cargo.toml", "tool/target/CACHEDIR.TAG", "tool/target/.rustc_info.json", "tool/target/debug/bin",
            "mac/Package.swift", "mac/.build/workspace-state.json", "mac/.build/out/Products/bin",
            "mac/.build/checkouts/repo/.git/config", "other/target/personal", "other/Cargo.toml",
            "other/package.json", "other/node_modules/data", "other/build/report", "other/dist/data",
        ] { try home.makeFile("Projects/\(path)") }
        let result = scanner(home).scan(in: root)
        #expect(!result.incomplete)
        #expect(Set(result.items.map(\.kind)) == [.npm, .next, .swift, .cargo])
        #expect(result.items.count == 4)
        #expect(result.items.allSatisfy { !$0.isRecent && $0.size > 0 })
        #expect(result.items.first { $0.kind == .swift }?.url.lastPathComponent == "out")
        #expect(result.items.first { $0.kind == .next }?.url.lastPathComponent == "cache")
    }

    @Test func protectsActiveProjectsAndRechecksSourceActivity() throws {
        let home = try TemporaryHome()
        let root = try npm(home)
        let recent = ProjectScanner(home: home.url)
        let active = try #require(recent.scan(in: root).items.first)
        #expect(active.isRecent)
        let reject: FileRemover.Operation = { _, _ in Issue.record("Active project must stay in place") }
        #expect(!recent.moveToTrash(active, excluding: ExclusionList(), operation: reject))
        let tool = scanner(home)
        let idle = try #require(tool.scan(in: root).items.first)
        let source = try home.makeFile("Projects/app/src/component/main.js")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 9 * 86_400)], ofItemAtPath: source.path)
        #expect(tool.scan(in: root).items.first?.isRecent == true)
        #expect(!tool.moveToTrash(idle, excluding: ExclusionList(), operation: reject))
    }

    @Test func protectsExclusionsNestedRepositoriesAndChangedContents() throws {
        let home = try TemporaryHome()
        let root = try npm(home)
        let tool = scanner(home)
        let item = try #require(tool.scan(in: root).items.first)
        let protected = ExclusionList([item.url.appending(path: "a/index.js")])
        #expect(tool.scan(in: root, excluding: protected).items.isEmpty)
        let recorder = OperationRecorder()
        let record: FileRemover.Operation = { url, method in
            #expect(method == .moveToTrash)
            recorder.record(url)
        }
        #expect(!tool.moveToTrash(item, excluding: protected, operation: record))
        #expect(tool.moveToTrash(item, excluding: ExclusionList(), operation: record))
        try home.makeFile("Projects/app/node_modules/a/added.js")
        #expect(!tool.moveToTrash(item, excluding: ExclusionList(), operation: record))
        try home.makeFile("Projects/app/node_modules/a/.git/config")
        #expect(tool.scan(in: root).items.isEmpty)
        #expect(recorder.urls == [item.url])
    }

    @Test func skipsEditsAfterInstallAndUnverifiedProjectFolders() throws {
        let home = try TemporaryHome()
        let tool = scanner(home)
        let project = try npm(home)
        let file = project.appending(path: "node_modules/a/index.js")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 86_400)], ofItemAtPath: file.path)
        #expect(tool.scan(in: project).items.isEmpty)
        let hidden = try npm(home, "Projects/.private/test")
        let library = try npm(home, "Library/Projects/test")
        #expect(tool.scan(in: hidden).items.isEmpty)
        #expect(tool.scan(in: library).items.isEmpty)
        let nested = try npm(home, "Projects/a/b/c/d/e/test")
        #expect(tool.scan(in: home.url.appending(path: "Projects")).items.isEmpty)
        #expect(tool.scan(in: nested).items.count == 1)
    }

    @Test func rejectsLinksAndOutOfScopeRoots() throws {
        let home = try TemporaryHome()
        let other = try TemporaryHome()
        let project = try npm(home)
        let outside = try npm(other)
        let tool = scanner(home)
        let linked = home.url.appending(path: "Alias")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: project)
        #expect(tool.scan(in: linked).items.isEmpty)
        #expect(tool.scan(in: outside).items.isEmpty)
        #expect(tool.scan(in: home.url).items.isEmpty)
        let original = try #require(tool.scan(in: project).items.first)
        try FileManager.default.moveItem(at: original.url, to: home.url.appending(path: "Elsewhere"))
        try FileManager.default.createSymbolicLink(
            at: original.url, withDestinationURL: home.url.appending(path: "Elsewhere"))
        #expect(tool.scan(in: project).items.isEmpty)
        let moved = tool.moveToTrash(original, excluding: ExclusionList()) { _, _ in Issue.record("Link was followed") }
        #expect(!moved)
    }

    @Test func rechecksCacheContentsAndNeverFollowsRedirectedBuildParents() throws {
        let home = try TemporaryHome()
        let project = try home.makeFolder("Projects/web")
        try home.makeFile("Projects/web/package.json")
        try home.makeFile("Projects/web/.next/build-manifest.json")
        let payload = try home.makeFile("Projects/web/.next/cache/webpack/blob")
        let tool = scanner(home)
        let original = try #require(tool.scan(in: project).items.first)
        let reject: FileRemover.Operation = { _, _ in Issue.record("Unreviewed cache removal") }
        try Data(repeating: 2, count: 4096).write(to: payload, options: .atomic)
        #expect(!tool.moveToTrash(original, excluding: ExclusionList(), operation: reject))
        let updated = try #require(tool.scan(in: project).items.first)
        let parent = project.appending(path: ".next")
        let other = home.url.appending(path: "Elsewhere")
        try FileManager.default.moveItem(at: parent, to: other)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: other)
        #expect(tool.scan(in: project).items.isEmpty)
        #expect(!tool.moveToTrash(updated, excluding: ExclusionList(), operation: reject))
    }

    @Test func neverOffersNestedRepositoriesOrPrivateConfiguration() throws {
        let home = try TemporaryHome()
        let folder = try home.makeFolder("Projects")
        for (index, marker) in [".git/config", ".env.local", "personal.pem"].enumerated() {
            let project = "Projects/site\(index)"
            try home.makeFile("\(project)/package.json")
            try home.makeFile("\(project)/.next/build-manifest.json")
            try home.makeFile("\(project)/.next/cache/sub/\(marker)")
        }
        #expect(scanner(home).scan(in: folder).items.isEmpty)
    }

    @Test func protectsGitTrackedOutputsEvenWhenAddedAfterReview() throws {
        let home = try TemporaryHome()
        let project = try npm(home)
        let repo = project.deletingLastPathComponent()
        let git = URL(filePath: "/usr/bin/git")
        let env = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
        let options = ["-C", repo.path, "-c", "core.hooksPath=/dev/null"]
        let setup = Launchd.execute(git, options + ["init", "-q"], environment: env)
        try #require(setup.status == 0)
        let tool = scanner(home)
        let item = try #require(tool.scan(in: project).items.first)
        let stage = Launchd.execute(git, options + ["add", "app/node_modules/a/index.js"], environment: env)
        try #require(stage.status == 0)
        #expect(tool.scan(in: project).items.isEmpty)
        let moved = tool.moveToTrash(item, excluding: ExclusionList()) { _, _ in
            Issue.record("Tracked output removed")
        }
        #expect(!moved)
    }
}
