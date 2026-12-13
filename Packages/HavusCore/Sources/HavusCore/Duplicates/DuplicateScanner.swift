import CryptoKit
import Darwin
import Foundation
import os

/// Compares the data of local files. A name, a size or a partial fingerprint alone never makes a duplicate.
public struct DuplicateScanner: Sendable {
    public struct File: Identifiable, Equatable, Sendable {
        public let url: URL
        public let mayShareBlocks: Bool
        public var id: URL { url }
        public var size: Int64 { stamp.length }
        fileprivate let root: URL
        fileprivate let stamp: Stamp
    }

    public struct Group: Identifiable, Sendable {
        public let files: [File]
        public var id: URL { files[0].url }
        public var size: Int64 { files[0].size }
        fileprivate let digest: Data

        public func retaining(_ include: (File) -> Bool) -> Group? {
            let kept = files.filter(include)
            return kept.count < 2 ? nil : Group(files: kept, digest: digest)
        }

        /// Pick a witness outside the entire selection, never another file queued for the Trash.
        public func review(_ selection: Set<URL>) -> [Move] {
            guard let kept = files.first(where: { !selection.contains($0.id) }) else { return [] }
            return files.compactMap { file in
                selection.contains(file.id) ? Move(file: file, kept: kept, digest: digest) : nil
            }
        }
    }

    public struct Move: Sendable {
        public let file: File
        public let kept: File
        fileprivate let digest: Data
    }

    public struct Result: Sendable {
        public fileprivate(set) var groups: [Group] = []
        public fileprivate(set) var incomplete = false
    }

    fileprivate struct Identity: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
    }

    fileprivate struct Stamp: Equatable, Sendable {
        let identity: Identity
        let length: Int64
        let changedSeconds: Int
        let changedNanos: Int

        init?(_ info: stat) {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_nlink == 1,
                info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0
            else { return nil }
            identity = Identity(device: info.st_dev, inode: info.st_ino)
            length = info.st_size
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }
    }

    private static let sampleBytes: Int64 = 65_536
    private static let ignoredExtensions: Set<String> = [
        "dmg", "pkg", "mpkg", "xip", "sparseimage", "download", "crdownload", "part", "icloud",
    ]
    private let home: URL
    private let base: URL
    private let media: MediaLibraries

    public init(home: URL = .homeDirectory) {
        self.home = home.standardizedFileURL
        base = PathGuard.resolved(home)
        media = MediaLibraries(home: base)
    }

    /// The caller chooses every root. Overlapping roots and multiple names for the same file cannot add copies.
    public func scan(
        in roots: [URL], excluding exclusions: ExclusionList = ExclusionList(),
        progress: (@Sendable (ScanUpdate) -> Void)? = nil
    ) -> Result {
        DiskUsageScanner.withoutDownloading {
            guard let device = rootDevice else { return Result(incomplete: true) }
            var result = Result()
            var visited = 0
            progress?(.discovering(0))
            var seen: Set<Identity> = []
            var sizes: [Int64: [File]] = [:]
            for folder in roots {
                if Task.isCancelled { return Result() }
                guard let root = checkedRoot(folder), !exclusions.covers(root) else {
                    result.incomplete = true
                    continue
                }
                let failed = OSAllocatedUnfairLock(initialState: false)
                guard
                    let walk = FileManager.default.enumerator(
                        at: root, includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                        errorHandler: { _, _ in
                            failed.withLock { $0 = true }
                            return true
                        })
                else {
                    result.incomplete = true
                    continue
                }
                while let url = walk.nextObject() as? URL {
                    if Task.isCancelled { return Result() }
                    visited += 1
                    if visited.isMultiple(of: 128) { progress?(.discovering(visited)) }
                    autoreleasepool {
                        do {
                            let info = try Self.metadata(url)
                            if info.st_mode & S_IFMT == S_IFDIR {
                                if try exclusions.covers(url) || !isAllowedFolder(url, info: info, device: device) {
                                    walk.skipDescendants()
                                }
                                return
                            }
                            guard let stamp = Stamp(info), stamp.identity.device == device,
                                !Self.ignoredExtensions.contains(url.pathExtension.lowercased()),
                                !seen.contains(stamp.identity), !exclusions.blocks(url)
                            else { return }
                            let values = try url.resourceValues(forKeys: [.isAliasFileKey, .mayShareFileContentKey])
                            guard values.isAliasFile == false else { return }
                            let file = File(
                                url: url, mayShareBlocks: values.mayShareFileContent == true, root: root, stamp: stamp)
                            seen.insert(stamp.identity)
                            sizes[file.size, default: []].append(file)
                        } catch {
                            walk.skipDescendants()
                            result.incomplete = true
                        }
                    }
                }
                if failed.withLock({ $0 }) { result.incomplete = true }
            }
            let total = sizes.values.reduce(0) { $0 + ($1.count > 1 ? $1.count : 0) }
            var checked = 0
            if total > 0 { progress?(.comparing(checked: 0, total: total)) }
            func advance(_ count: Int) {
                let prior = checked
                checked += count
                if checked == total || prior / 32 != checked / 32 {
                    progress?(.comparing(checked: checked, total: total))
                }
            }
            for (size, files) in sizes where files.count > 1 {
                if Task.isCancelled { return Result() }
                let samples = Self.buckets(files, limit: Self.sampleBytes, incomplete: &result.incomplete)
                advance(files.count - samples.values.reduce(0) { $0 + ($1.count > 1 ? $1.count : 0) })
                for (sample, matches) in samples where matches.count > 1 {
                    if Task.isCancelled { return Result() }
                    let full: [Data: [File]]
                    if size <= Self.sampleBytes {
                        full = [sample: matches]
                        advance(matches.count)
                    } else {
                        full = Self.buckets(matches, limit: size, incomplete: &result.incomplete) { advance(1) }
                    }
                    for (digest, copies) in full where copies.count > 1 {
                        let ordered = copies.sorted { $0.url.path < $1.url.path }
                        result.groups.append(Group(files: ordered, digest: digest))
                    }
                }
            }
            result.groups.sort { $0.size == $1.size ? $0.id.path < $1.id.path : $0.size > $1.size }
            return Task.isCancelled ? Result() : result
        }
    }

    /// Compare against an unselected copy again at removal time. A missing or changed witness stops the move.
    public func moveToTrash(
        _ move: Move, excluding exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> Bool {
        moveResult(move, excluding: exclusions, operation: operation) == .moved
    }

    public func moveResult(
        _ move: Move, excluding exclusions: ExclusionList,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> ReviewedMove {
        DiskUsageScanner.withoutDownloading {
            let file = move.file
            let kept = move.kept
            guard !Task.isCancelled, file.stamp.identity != kept.stamp.identity, file.size == kept.size,
                !exclusions.blocks(file.url), !exclusions.blocks(kept.url),
                checkedRoot(file.url.deletingLastPathComponent()) != nil,
                checkedRoot(kept.url.deletingLastPathComponent()) != nil,
                (try? Self.hash(file, limit: file.size, comparing: kept)) == move.digest,
                Self.unchanged(file), Self.unchanged(kept)
            else { return .changed }
            let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
            return ReviewedMove(remover.remove([file.url], method: .moveToTrash, allowedRoots: [file.root]))
        }
    }

    private var rootDevice: dev_t? { (try? Self.metadata(home))?.st_dev }

    /// Validate every ancestor, including when a subfolder of a package or a linked folder was picked directly.
    private func checkedRoot(_ folder: URL) -> URL? {
        guard folder.isFileURL, let device = rootDevice else { return nil }
        let parts = folder.standardizedFileURL.pathComponents
        let prefix = parts.starts(with: home.pathComponents) ? home : base
        guard PathGuard.isStrictlyInside(parts, prefix.pathComponents) else { return nil }
        let relative = parts.dropFirst(prefix.pathComponents.count)
        guard !["library", "applications"].contains(relative.first?.lowercased() ?? "") else { return nil }
        var current = base
        for part in relative {
            current = current.appending(component: part, directoryHint: .isDirectory)
            guard let info = try? Self.metadata(current),
                (try? isAllowedFolder(current, info: info, device: device)) == true
            else {
                return nil
            }
        }
        return current
    }

    private func isAllowedFolder(_ url: URL, info: stat, device: dev_t) throws -> Bool {
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_dev == device,
            info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0, !url.lastPathComponent.hasPrefix("."),
            url.lastPathComponent.lowercased() != "node_modules", !media.contain(url),
            try url.resourceValues(forKeys: [.isPackageKey]).isPackage == false
        else { return false }
        var git = stat()
        if lstat(url.path + "/.git", &git) == 0 { return false }
        guard errno == ENOENT else { throw CocoaError(.fileReadUnknown) }
        return true
    }

    private static func metadata(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        return info
    }

    private static func unchanged(_ file: File) -> Bool {
        guard let info = try? metadata(file.url) else { return false }
        return Stamp(info) == file.stamp
    }

    private static func buckets(
        _ files: [File], limit: Int64, incomplete: inout Bool, checked: () -> Void = {}
    ) -> [Data: [File]] {
        var buckets: [Data: [File]] = [:]
        for file in files {
            if Task.isCancelled { break }
            defer { checked() }
            do {
                let digest = try hash(file, limit: limit)
                buckets[digest, default: []].append(file)
            } catch {
                incomplete = true
            }
        }
        return buckets
    }

    private static func reader(_ file: File) throws -> FileHandle {
        let descriptor = open(file.url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, Stamp(info) == file.stamp else { throw CocoaError(.fileReadUnknown) }
        // The ordinary data stream isn't the whole document if a resource fork is present.
        let fork = fgetxattr(descriptor, "com.apple.ResourceFork", nil, 0, 0, 0)
        guard fork == 0 || (fork < 0 && errno == ENOATTR) else { throw CocoaError(.fileReadUnknown) }
        return handle
    }

    /// Stream in bounded chunks, checking cancellation even during a multi-gigabyte file.
    private static func hash(_ file: File, limit: Int64, comparing kept: File? = nil) throws -> Data {
        let handle = try reader(file)
        defer { try? handle.close() }
        let witness = try kept.map(reader)
        defer { try? witness?.close() }
        var hash = SHA256()
        var remaining = min(file.size, limit)
        while remaining > 0 {
            try Task.checkCancellation()
            let count = Int(min(remaining, 1_048_576))
            try autoreleasepool {
                guard let data = try handle.read(upToCount: count), data.count == count else {
                    throw CocoaError(.fileReadUnknown)
                }
                if let witness, try witness.read(upToCount: count) != data { throw CocoaError(.fileReadCorruptFile) }
                hash.update(data: data)
            }
            remaining -= Int64(count)
        }
        guard unchanged(file) else { throw CocoaError(.fileReadUnknown) }
        return Data(hash.finalize())
    }
}
