import Darwin
import Foundation

/// Explicit, local project scans only. Nothing in a project is loaded as code or run to determine its build paths.
public struct ProjectScanner: Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case npm = "node_modules"
        case next = ".next/cache"
        case swift = ".build/out"
        case cargo = "target"

        /// Require both a project manifest and tool-generated evidence. Never infer a project from `build` or `dist`.
        fileprivate var markers: [String] {
            switch self {
            case .npm: ["package.json", "package-lock.json", "node_modules/.package-lock.json"]
            case .next: ["package.json", ".next/build-manifest.json"]
            case .swift: ["Package.swift", ".build/workspace-state.json"]
            case .cargo: ["Cargo.toml", "target/.rustc_info.json", "target/CACHEDIR.TAG"]
            }
        }
    }

    public struct Item: Identifiable, Sendable, Equatable {
        public let project: URL
        public let kind: Kind
        public let url: URL
        public let size: Int64
        public let lastActivity: Date
        public let isRecent: Bool
        public var id: URL { url }
        fileprivate let fingerprint: Int
    }

    public struct Result: Sendable {
        public fileprivate(set) var items: [Item] = []
        public fileprivate(set) var incomplete = false
    }

    private static let skipped = ["node_modules", "target", "vendor", "pods", "build", "dist"]
    private let home: URL
    private let now: @Sendable () -> Date

    public init(home: URL = .homeDirectory, now: @escaping @Sendable () -> Date = { .now }) {
        self.home = home.standardizedFileURL
        self.now = now
    }

    /// Search the chosen folder and four levels below it. Do not discover projects inside generated directories.
    public func scan(
        in root: URL, excluding exclusions: ExclusionList = ExclusionList(),
        progress: (@Sendable (ScanUpdate) -> Void)? = nil
    ) -> Result {
        DiskUsageScanner.withoutDownloading {
            guard root.isFileURL, !exclusions.covers(root) else { return Result(incomplete: true) }
            var result = Result()
            var pending = [(root.standardizedFileURL, 0)]
            let date = now()
            var visited = 0
            var measured = 0
            while let (project, depth) = pending.popLast() {
                if Task.isCancelled { return Result() }
                visited += 1
                if visited == 1 || visited.isMultiple(of: 32) { progress?(.discovering(visited)) }
                guard validProjectPath(project) else {
                    if depth == 0 { result.incomplete = true }
                    continue
                }
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: project.path) else {
                    result.incomplete = true
                    continue
                }
                let types = Kind.allCases.filter { kind in
                    names.contains(kind.markers[0]) && names.contains(String(kind.rawValue.prefix { $0 != "/" }))
                }
                if !types.isEmpty {
                    do {
                        let activity = try sourceActivity(project, exclusions: exclusions)
                        for kind in types {
                            if let item = try inspect(
                                project, kind, activity: activity, date: date, exclusions: exclusions,
                                tick: {
                                    measured += 1
                                    if measured == 1 || measured.isMultiple(of: 256) { progress?(.measuring(measured)) }
                                })
                            {
                                result.items.append(item)
                            }
                        }
                    } catch {
                        result.incomplete = true
                    }
                }
                guard depth < 4 else { continue }
                for name in names where Self.discoverable(name) {
                    if Task.isCancelled { return Result() }
                    let child = project.appending(component: name, directoryHint: .isDirectory)
                    guard let entry = Self.metadata(child), entry.st_mode & S_IFMT == S_IFDIR,
                        !exclusions.covers(child)
                    else { continue }
                    pending.append((child, depth + 1))
                }
            }
            progress?(measured > 0 ? .measuring(measured) : .discovering(visited))
            result.items.sort { $0.size == $1.size ? $0.url.path < $1.url.path : $0.size > $1.size }
            return result
        }
    }

    /// Recompute evidence, project activity and the entire metadata fingerprint before handing off to FileRemover.
    public func moveToTrash(
        _ item: Item, excluding exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> Bool {
        moveResult(item, excluding: exclusions, operation: operation) == .moved
    }

    public func moveResult(
        _ item: Item, excluding exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> ReviewedMove {
        DiskUsageScanner.withoutDownloading {
            guard !Task.isCancelled, !item.isRecent, validProjectPath(item.project), !exclusions.blocks(item.url),
                let activity = try? sourceActivity(item.project, exclusions: exclusions),
                let current = try? inspect(
                    item.project, item.kind, activity: activity, date: now(), exclusions: exclusions),
                current == item, validProjectPath(item.project)
            else { return .changed }
            let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
            return ReviewedMove(remover.remove([item.url], method: .moveToTrash, allowedRoots: [item.project]))
        }
    }

    private func inspect(
        _ project: URL, _ kind: Kind, activity: Date, date: Date, exclusions: ExclusionList, tick: () -> Void = {}
    ) throws -> Item? {
        let target = project.appending(path: kind.rawValue, directoryHint: .isDirectory)
        guard !exclusions.blocks(target), let root = Self.metadata(project) else { return nil }
        // In particular, never descend through a linked .build or .next parent.
        if let slash = kind.rawValue.firstIndex(of: "/") {
            let parent = project.appending(component: String(kind.rawValue[..<slash]), directoryHint: .isDirectory)
            guard let info = Self.metadata(parent), info.st_mode & S_IFMT == S_IFDIR, info.st_dev == root.st_dev,
                Self.metadata(parent.appending(component: ".git", directoryHint: .notDirectory)) == nil
            else { return nil }
        }
        guard let info = Self.metadata(target), info.st_mode & S_IFMT == S_IFDIR, info.st_dev == root.st_dev else {
            return nil
        }
        var state = Measurement(latest: activity)
        for marker in kind.markers {
            let url = project.appending(path: marker, directoryHint: .notDirectory)
            guard !exclusions.blocks(url), let file = Self.metadata(url), file.st_mode & S_IFMT == S_IFREG,
                file.st_size > 0
            else { return nil }
            state.record(marker, file)
            if kind == .npm, marker == "node_modules/.package-lock.json" { state.installDate = Self.modified(file) }
        }
        // A large dependency tree can take some time to walk. Check the Git index after that walk.
        guard try state.measure(target, device: root.st_dev, tick: tick), state.bytes > 0, !Task.isCancelled,
            try untracked(target, project: project), let final = Self.metadata(target),
            info.st_dev == final.st_dev, info.st_ino == final.st_ino,
            info.st_ctimespec.tv_sec == final.st_ctimespec.tv_sec,
            info.st_ctimespec.tv_nsec == final.st_ctimespec.tv_nsec
        else { return nil }
        return Item(
            project: project, kind: kind, url: target, size: state.bytes, lastActivity: state.latest,
            isRecent: date.timeIntervalSince(state.latest) < 7 * 86_400, fingerprint: state.digest.finalize())
    }

    private static func discoverable(_ name: String) -> Bool {
        !name.hasPrefix(".") && !skipped.contains(name.lowercased())
    }

    /// A caller can also select a nested folder directly, so validate every component from home down.
    private func validProjectPath(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard url.isFileURL, PathGuard.isStrictlyInside(parts, home.pathComponents),
            let base = Self.metadata(home)
        else { return false }
        let relative = parts.dropFirst(home.pathComponents.count)
        guard !["library", "applications"].contains(relative.first?.lowercased() ?? "") else { return false }
        var folder = home
        for name in relative {
            folder = folder.appending(component: name, directoryHint: .isDirectory)
            guard Self.discoverable(name), let info = Self.metadata(folder), info.st_mode & S_IFMT == S_IFDIR,
                info.st_dev == base.st_dev,
                (try? folder.resourceValues(forKeys: [.isPackageKey]).isPackage) == false
            else { return false }
        }
        return true
    }

    /// Refuse if the index contains a target, if its state is unknown, or if the repository is a worktree link.
    private func untracked(_ target: URL, project: URL) throws -> Bool {
        var folder = project
        while folder.pathComponents.count >= home.pathComponents.count {
            let git = folder.appending(component: ".git", directoryHint: .notDirectory)
            var info = stat()
            if lstat(git.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { return false }
                let relative = target.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
                let result = Launchd.execute(
                    URL(filePath: "/usr/bin/git"),
                    [
                        "--no-optional-locks", "--no-pager", "--literal-pathspecs", "-c", "core.fsmonitor=false",
                        "-c", "core.hooksPath=/dev/null", "-C", folder.path, "ls-files", "--cached", "-z", "--",
                        relative,
                    ],
                    environment: [
                        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0",
                        "GIT_NO_LAZY_FETCH": "1", "PATH": "/usr/bin:/bin",
                    ])
                guard result.status == 0 else { throw CocoaError(.fileReadUnknown) }
                if !result.output.isEmpty { return false }
            } else if errno != ENOENT {
                throw CocoaError(.fileReadUnknown)
            }
            if folder.pathComponents.count == home.pathComponents.count { break }
            folder.deleteLastPathComponent()
        }
        return true
    }

    /// Read ordinary source file dates, not the project's directory timestamp: moving another reviewed artifact
    /// changes the latter. A project being edited must not become eligible just because its last build is old.
    private func sourceActivity(_ project: URL, exclusions: ExclusionList) throws -> Date {
        var latest = Date.distantPast
        var stack = [project]
        guard let device = Self.metadata(project)?.st_dev else { throw CocoaError(.fileReadUnknown) }
        while let folder = stack.popLast() {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where Self.discoverable(name) {
                try Task.checkCancellation()
                let url = folder.appending(component: name, directoryHint: .notDirectory)
                if exclusions.covers(url) { continue }
                guard let info = Self.metadata(url), info.st_dev == device else { throw CocoaError(.fileReadUnknown) }
                if info.st_mode & S_IFMT == S_IFDIR {
                    guard try url.resourceValues(forKeys: [.isPackageKey]).isPackage == false else { continue }
                    stack.append(url)
                } else if info.st_mode & S_IFMT == S_IFREG {
                    latest = max(latest, Self.modified(info))
                }
            }
        }
        return latest
    }

    private static func metadata(_ url: URL) -> stat? {
        // URL.path omits the directory hint's trailing slash, so lstat sees a link rather than its destination.
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        return info
    }

    private static func modified(_ info: stat) -> Date {
        Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }

    private struct Measurement {
        var latest: Date
        var bytes: Int64 = 0
        var installDate: Date?
        // Ephemeral: both passes use this process's Hasher seed. Never persist names or file contents.
        var digest = Hasher()

        mutating func record(_ name: String, _ info: stat) {
            digest.combine(name)
            digest.combine(info.st_dev)
            digest.combine(info.st_ino)
            digest.combine(info.st_size)
            digest.combine(info.st_ctimespec.tv_sec)
            digest.combine(info.st_ctimespec.tv_nsec)
            latest = max(latest, ProjectScanner.modified(info))
        }

        mutating func measure(_ root: URL, device: dev_t, tick: () -> Void) throws -> Bool {
            var pending = [root]
            while let url = pending.popLast() {
                try Task.checkCancellation()
                tick()
                guard let info = ProjectScanner.metadata(url), info.st_dev == device else {
                    throw CocoaError(.fileReadUnknown)
                }
                record(url.lastPathComponent, info)
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    for name in try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() {
                        let lower = name.lowercased()
                        guard ![".git", ".hg", ".svn", ".env", ".ssh"].contains(lower), !lower.hasPrefix(".env."),
                            ![".pem", ".p12", ".key"].contains(where: lower.hasSuffix)
                        else { return false }
                        pending.append(url.appending(component: name, directoryHint: .notDirectory))
                    }
                case S_IFREG:
                    // A package file newer than npm's hidden lockfile could have been patched by hand.
                    if let installDate, ProjectScanner.modified(info) > installDate { return false }
                    bytes += Int64(info.st_blocks) * 512
                case S_IFLNK:
                    // npm's .bin contains links. Moving the parent folder never follows these links.
                    if url == root { return false }
                default: return false
                }
            }
            return true
        }
    }
}
