import Darwin
import Foundation

/// Inspect metadata only. A selectable row must be restorable as a single Trash item.
enum BrowserProfileData {
    enum Skip: Error { case unsafe }

    struct Snapshot: Equatable, Sendable {
        let url: URL
        let size: Int64
        let identity: ReviewIdentity
        var tree: Int?
        var emptyWAL: ReviewIdentity?
    }

    /// The caller checks the path through the profile directory for links on both passes.
    static func inspect(
        _ kind: BrowserCacheScanner.Kind, in profile: URL, browser: WebBrowser, excluding exclusions: ExclusionList
    ) throws -> Snapshot? {
        if browser == .safari {
            guard kind == .cache else { return nil }
            return try directory(.networkCache, in: profile, excluding: exclusions)
        }
        let marker = browser == .firefox ? "prefs.js" : "Preferences"
        guard let info = try metadata(profile.appending(component: marker, directoryHint: .notDirectory)),
            info.st_mode & S_IFMT == S_IFREG
        else { return nil }
        switch kind {
        case .history where browser != .firefox:
            return try database(profile.appending(component: "History", directoryHint: .notDirectory), exclusions)
        case .formHistory where browser == .firefox:
            return try database(
                profile.appending(component: "formhistory.sqlite", directoryHint: .notDirectory), exclusions)
        case .cookies:
            if browser == .firefox {
                return try database(
                    profile.appending(component: "cookies.sqlite", directoryHint: .notDirectory), exclusions,
                    allowEmptyWAL: true)
            }
            // Never guess which copy is active during a profile migration.
            let legacy = profile.appending(component: "Cookies", directoryHint: .notDirectory)
            let network = profile.appending(component: "Network", directoryHint: .isDirectory)
            if let folder = try metadata(network) {
                guard folder.st_mode & S_IFMT == S_IFDIR else { throw Skip.unsafe }
                let current = network.appending(component: "Cookies", directoryHint: .notDirectory)
                if try metadata(current) != nil {
                    guard try metadata(legacy) == nil else { throw Skip.unsafe }
                    return try database(current, exclusions)
                }
            }
            return try database(legacy, exclusions)
        case .siteData where browser != .firefox:
            return try directory(.indexedDB, in: profile, excluding: exclusions)
        default:
            // Firefox Places contains bookmarks too. Never move it or a shared storage tree.
            return nil
        }
    }

    private static func metadata(_ url: URL) throws -> stat? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadUnknown)
        }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { throw Skip.unsafe }
        return info
    }

    private static func database(_ url: URL, _ exclusions: ExclusionList, allowEmptyWAL: Bool = false) throws
        -> Snapshot?
    {
        guard !exclusions.blocks(url), let file = try metadata(url) else { return nil }
        guard file.st_nlink == 1, let identity = ReviewIdentity(url, regularOnly: true) else { throw Skip.unsafe }
        // Firefox can leave a zero-byte cookie WAL after quitting. It has no frames. Leave it
        // in place and compare its identity at confirmation, even if it is still empty.
        let wal = URL(filePath: url.path + "-wal", directoryHint: .notDirectory)
        var emptyWAL: ReviewIdentity?
        if let info = try metadata(wal) {
            guard allowEmptyWAL, info.st_nlink == 1, info.st_size == 0,
                let current = ReviewIdentity(wal, regularOnly: true), current.length == 0,
                current.device == identity.device
            else { throw Skip.unsafe }
            emptyWAL = current
        }
        guard try metadata(URL(filePath: url.path + "-shm", directoryHint: .notDirectory)) == nil else {
            throw Skip.unsafe
        }
        if let journal = try metadata(URL(filePath: url.path + "-journal", directoryHint: .notDirectory)) {
            // TRUNCATE mode can leave an empty rollback journal, but never accept both kinds.
            guard emptyWAL == nil, journal.st_mode & S_IFMT == S_IFREG, journal.st_size == 0 else { throw Skip.unsafe }
        }
        let size = Int64(file.st_blocks) * 512
        guard size > 0, identity.length > 0 else { return nil }
        return Snapshot(url: url, size: size, identity: identity, emptyWAL: emptyWAL)
    }

    private enum Layout: String {
        case indexedDB = "IndexedDB"
        case networkCache = "NetworkCache"

        func validate(_ name: String, at depth: Int, info: stat) throws {
            let type = info.st_mode & S_IFMT
            switch (self, depth) {
            case (.indexedDB, 0):
                // Keep LevelDB and its blobs together. Never include extension or local-file origins.
                guard type == S_IFDIR,
                    name.wholeMatch(of: /https?_[A-Za-z0-9.-]+_[0-9]+\.indexeddb\.(leveldb|blob)/) != nil
                else { throw Skip.unsafe }
            case (.networkCache, 0):
                guard type == S_IFDIR, name.wholeMatch(of: /Version [0-9]+/) != nil else { throw Skip.unsafe }
            case (.networkCache, 1):
                if name == "salt" {
                    guard type == S_IFREG, info.st_nlink == 1, info.st_size > 0 else { throw Skip.unsafe }
                } else {
                    guard type == S_IFDIR, name == "Records" || name == "Blobs" else { throw Skip.unsafe }
                }
            default: break
            }
        }
    }

    private static func directory(_ layout: Layout, in profile: URL, excluding exclusions: ExclusionList) throws
        -> Snapshot?
    {
        let root = profile.appending(component: layout.rawValue, directoryHint: .isDirectory)
        guard !exclusions.blocks(root), let folder = try metadata(root) else { return nil }
        guard folder.st_mode & S_IFMT == S_IFDIR, let identity = ReviewIdentity(root) else { throw Skip.unsafe }
        var digest = Hasher()
        var size: Int64 = 0
        var hasPayload = false
        var outstandingLinks: [ino_t: Int] = [:]
        var pending = [(root, 0)]
        while let (directory, depth) = pending.popLast() {
            try Task.checkCancellation()
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            if layout == .networkCache && depth == 1 && !names.contains("salt") { throw Skip.unsafe }
            for name in names {
                try Task.checkCancellation()
                let child = directory.appending(component: name, directoryHint: .notDirectory)
                guard let info = try metadata(child), info.st_dev == identity.device else { throw Skip.unsafe }
                try layout.validate(name, at: depth, info: info)
                // An otherwise empty WebKit cache still has a salt file.
                if info.st_mode & S_IFMT == S_IFREG && (layout == .indexedDB || depth > 1) { hasPayload = true }
                switch info.st_mode & S_IFMT {
                case S_IFDIR: pending.append((child, depth + 1))
                case S_IFREG where info.st_nlink == 1: size += Int64(info.st_blocks) * 512
                case S_IFREG where layout == .networkCache && info.st_nlink > 1:
                    // WebKit links records to blobs. Count a blob once and require every link inside the cache.
                    let left = outstandingLinks[info.st_ino] ?? Int(info.st_nlink)
                    outstandingLinks[info.st_ino] = left - 1
                    if left == 1 { size += Int64(info.st_blocks) * 512 }
                default: throw Skip.unsafe
                }
                digest.combine(child.path)
                digest.combine(info.st_ino)
                digest.combine(info.st_size)
                digest.combine(info.st_ctimespec.tv_sec)
                digest.combine(info.st_ctimespec.tv_nsec)
            }
        }
        guard outstandingLinks.values.allSatisfy({ $0 == 0 }), identity == ReviewIdentity(root) else {
            throw Skip.unsafe
        }
        guard hasPayload, size > 0 else { return nil }
        return Snapshot(url: root, size: size, identity: identity, tree: digest.finalize())
    }
}
