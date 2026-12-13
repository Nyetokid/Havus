import Foundation

/// A disk map kept between launches, so Peta Disk can show the last one right away instead of scanning again.
///
/// The latest map can also hold volume capacity measured at scan time. A file that can't be read, one in
/// another format, or a map of another folder counts as no map at all.
public struct DiskUsageSnapshot: Sendable {
    /// The folder that was scanned, with everything the scan kept inside it.
    public let root: DiskUsageItem
    /// When the scan started. Changes since then may be missing from the map.
    public let date: Date
    /// Whether Full Disk Access was on during the scan. Without it, macOS kept some folders closed.
    public let hadFullDiskAccess: Bool

    /// Older maps have no volume measurement. Never substitute a live reading for that historical value.
    public let disk: DiskSpace?

    public init(root: DiskUsageItem, date: Date, hadFullDiskAccess: Bool, disk: DiskSpace? = nil) {
        self.disk = disk
        self.root = root
        self.date = date
        self.hadFullDiskAccess = hadFullDiskAccess
    }

    /// Writes the map to `file` in one step, replacing the one there, and creates the folder that holds it.
    public func save(to file: URL, previous: DiskUsageSnapshot? = nil) throws {
        // Keep at most one previous map, and only if it describes the same scope. Both maps change atomically.
        let earlier = previous.flatMap { old -> Stored.Earlier? in
            guard old.root.id == root.id, old.date < date, old.hadFullDiskAccess == hadFullDiskAccess else {
                return nil
            }
            return Stored.Earlier(date: old.date, root: Node(old.root))
        }
        let stored = Stored(
            format: Stored.currentFormat, folder: Self.path(of: root.url), date: date,
            hadFullDiskAccess: hadFullDiskAccess, root: Node(root), disk: disk, earlier: earlier)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(stored)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// The map in `file`, if it's a map of `folder`. `nil` when there's none, or none Havus can use.
    public static func load(from file: URL, of folder: URL) -> DiskUsageSnapshot? {
        loadMaps(from: file, of: folder)?.latest
    }

    public static func loadMaps(from file: URL, of folder: URL) -> (latest: Self, previous: Self?)? {
        guard let data = try? Data(contentsOf: file),
            let stored = try? PropertyListDecoder().decode(Stored.self, from: data),
            stored.format == Stored.currentFormat, stored.folder == path(of: folder)
        else { return nil }
        let latest = Self(
            root: stored.root.item(at: folder), date: stored.date, hadFullDiskAccess: stored.hadFullDiskAccess,
            disk: stored.disk)
        let previous = stored.earlier.flatMap { earlier -> Self? in
            guard earlier.date < stored.date else { return nil }
            return Self(
                root: earlier.root.item(at: folder), date: earlier.date, hadFullDiskAccess: stored.hadFullDiskAccess)
        }
        return (latest, previous)
    }

    private static func path(of url: URL) -> String {
        url.standardizedFileURL.path
    }
}

/// The file's contents. A change to ``Node`` needs a new ``currentFormat``, so older files are left alone.
private struct Stored: Codable {
    static let currentFormat = 1

    let format: Int
    /// The scanned folder's path.
    let folder: String
    let date: Date
    let hadFullDiskAccess: Bool
    let root: Node
    let disk: DiskSpace?
    /// Optional so a single-map file saved by an older Havus build remains a usable baseline.
    let earlier: Earlier?

    struct Earlier: Codable {
        let date: Date
        let root: Node
    }
}

/// One item on the map. Its place comes from the folder that holds it, so only its name is kept, and the keys are
/// short: a home folder's map can hold tens of thousands of items.
private struct Node: Codable {
    let name: String
    let kind: Kind
    let bytes: Int64
    let isComplete: Bool
    /// `nil` for a folder the scan kept no list for, which isn't the same as an empty list.
    let children: [Node]?
    let otherCount: Int
    let otherBytes: Int64

    /// Its own numbers, so the file doesn't change with ``DiskUsageItem/Kind``.
    enum Kind: Int, Codable {
        case folder, package, file

        init(_ kind: DiskUsageItem.Kind) {
            self =
                switch kind {
                case .folder: .folder
                case .package: .package
                case .file: .file
                }
        }

        var itemKind: DiskUsageItem.Kind {
            switch self {
            case .folder: .folder
            case .package: .package
            case .file: .file
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case name = "n", kind = "k", bytes = "b", isComplete = "c", children = "l", otherCount = "oc"
        case otherBytes = "ob"
    }

    init(_ item: DiskUsageItem) {
        name = item.name
        kind = Kind(item.kind)
        bytes = item.bytes
        isComplete = item.isComplete
        children = item.children?.map(Node.init)
        otherCount = item.otherItems.count
        otherBytes = item.otherItems.bytes
    }

    /// The item, at `url`. Its children's URLs are built the way a scan finds them: a folder's ends in a slash.
    func item(at url: URL) -> DiskUsageItem {
        DiskUsageItem(
            url: url, kind: kind.itemKind, bytes: bytes, isComplete: isComplete,
            children: children?.map { child in
                let hint: URL.DirectoryHint = child.kind == .file ? .notDirectory : .isDirectory
                return child.item(at: url.appending(path: child.name, directoryHint: hint))
            },
            otherItems: DiskUsageItem.OtherItems(count: otherCount, bytes: otherBytes))
    }

    // Values most items share are left out of the file.

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(Kind.self, forKey: .kind)
        bytes = try container.decode(Int64.self, forKey: .bytes)
        isComplete = try container.decodeIfPresent(Bool.self, forKey: .isComplete) ?? true
        children = try container.decodeIfPresent([Node].self, forKey: .children)
        otherCount = try container.decodeIfPresent(Int.self, forKey: .otherCount) ?? 0
        otherBytes = try container.decodeIfPresent(Int64.self, forKey: .otherBytes) ?? 0
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encode(bytes, forKey: .bytes)
        if !isComplete { try container.encode(isComplete, forKey: .isComplete) }
        try container.encodeIfPresent(children, forKey: .children)
        if otherCount > 0 {
            try container.encode(otherCount, forKey: .otherCount)
            try container.encode(otherBytes, forKey: .otherBytes)
        }
    }
}
