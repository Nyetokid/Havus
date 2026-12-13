import Darwin
import Foundation

/// Installer extensions are a hint, not evidence that a file is disposable. Never open or mount a candidate.
public struct InstallerScanner: Sendable {
    public enum Availability: Sendable, Hashable {
        case available, attached, unknown
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public let url: URL
        public let size: Int64
        public let lastChange: Date
        public let availability: Availability
        public var id: URL { url }
        fileprivate let identity: Identity
    }

    public struct Result: Sendable {
        public fileprivate(set) var items: [Item] = []
        public fileprivate(set) var incomplete = false
    }

    fileprivate struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let length: off_t
        let changed: timespec

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.length == rhs.length
                && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
        }
    }

    private static let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    private let home: URL
    private let downloads: URL
    private let attachedImages: @Sendable () -> [URL]?

    public init(
        home: URL = .homeDirectory, attachedImages: @escaping @Sendable () -> [URL]? = InstallerScanner.diskImages
    ) {
        self.home = home
        downloads = home.appending(path: "Downloads", directoryHint: .isDirectory)
        self.attachedImages = attachedImages
    }

    /// Only direct children of the user's own Downloads folder. No recursive search of extracted files.
    public func scan(excluding exclusions: ExclusionList = ExclusionList()) -> Result {
        DiskUsageScanner.withoutDownloading {
            var result = Result()
            guard !Task.isCancelled, !exclusions.covers(downloads) else { return result }
            guard isLocalFolder,
                let names = try? FileManager.default.contentsOfDirectory(atPath: downloads.path(percentEncoded: false))
            else { return Result(incomplete: true) }
            lazy var images = attachedPaths()
            for name in names {
                if Task.isCancelled { return Result() }
                let url = downloads.appending(component: name, directoryHint: .notDirectory)
                let ext = url.pathExtension.lowercased()
                guard !name.hasPrefix("."), Self.extensions.contains(ext), !exclusions.blocks(url) else { continue }
                do {
                    if let item = try candidate(url, images: ext == "dmg" ? images : nil) {
                        result.items.append(item)
                    }
                } catch {
                    result.incomplete = true
                }
            }
            result.items.sort { $0.size == $1.size ? $0.url.path < $1.url.path : $0.size > $1.size }
            return result
        }
    }

    /// Check the attachment list again for each disk image, not just when the review sheet opens.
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
            guard item.availability == .available, !Task.isCancelled, !exclusions.blocks(item.url),
                item.url.deletingLastPathComponent().standardizedFileURL == downloads.standardizedFileURL
            else { return .blocked }
            let images = item.url.pathExtension.lowercased() == "dmg" ? attachedPaths() : nil
            switch Self.availability(of: item.url, images: images) {
            case .attached: return .attached
            case .unknown: return .unknown
            case .available: break
            }
            guard isLocalFolder, (try? candidate(item.url, images: images)) == item else { return .changed }
            let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
            return ReviewedMove(remover.remove([item.url], method: .moveToTrash, allowedRoots: [downloads]))
        }
    }

    private var isLocalFolder: Bool {
        var folder = stat()
        var parent = stat()
        return lstat(home.path(percentEncoded: false), &parent) == 0
            && lstat(home.path(percentEncoded: false) + "/Downloads", &folder) == 0
            && folder.st_mode & S_IFMT == S_IFDIR && folder.st_dev == parent.st_dev
            && folder.st_flags & UInt32(SF_DATALESS) == 0
    }

    func attachedPaths() -> Set<[String]>? {
        guard let images = attachedImages() else { return nil }
        return Set(images.map { PathGuard.normalized(PathGuard.resolved($0).pathComponents) })
    }

    /// Shared by Old Installers and Large & Old Files. An unknown attachment list must fail closed.
    static func availability(of url: URL, images: Set<[String]>?) -> Availability {
        guard url.pathExtension.lowercased() == "dmg" else { return .available }
        guard let images else { return .unknown }
        let key = PathGuard.normalized(PathGuard.resolved(url).pathComponents)
        return images.contains(key) ? .attached : .available
    }

    private func candidate(_ url: URL, images: Set<[String]>?) throws -> Item? {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0,
            info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0
        else { return nil }
        let values = try url.resourceValues(forKeys: [.isAliasFileKey, .addedToDirectoryDateKey])
        guard values.isAliasFile == false else { return nil }
        let date = max(
            Date(timeIntervalSince1970: Double(max(info.st_birthtimespec.tv_sec, info.st_mtimespec.tv_sec))),
            values.addedToDirectoryDate ?? .distantPast)
        let availability = Self.availability(of: url, images: images)
        return Item(
            url: url, size: Int64(info.st_blocks) * 512, lastChange: date, availability: availability,
            identity: Identity(
                device: info.st_dev, inode: info.st_ino, length: info.st_size, changed: info.st_ctimespec))
    }

    /// No user-supplied arguments. An unreadable or incomplete list is not proof that a DMG is detached.
    public static func diskImages() -> [URL]? {
        let result = Launchd.execute(URL(filePath: "/usr/bin/hdiutil"), ["info", "-plist"])
        guard result.status == 0 else { return nil }
        return imagePaths(in: Data(result.output.utf8))
    }

    static func imagePaths(in data: Data) -> [URL]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let images = plist["images"] as? [[String: Any]]
        else { return nil }
        var urls: [URL] = []
        for image in images {
            guard let path = image["image-path"] as? String, path.hasPrefix("/") else { return nil }
            urls.append(URL(filePath: path, directoryHint: .notDirectory))
        }
        return urls
    }
}
