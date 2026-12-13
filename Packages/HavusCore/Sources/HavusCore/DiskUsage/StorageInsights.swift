import Foundation

/// A breakdown of one saved home scan. No filesystem lookups, cleanup candidates or estimates from other tools.
public struct StorageInsights: Sendable {
    public enum Category: String, Sendable {
        case personal, downloads, applications, appData, developer, models, caches, trash, other
    }

    public struct Source: Identifiable, Sendable {
        public let id: URL
        public let bytes: Int64
        /// Only the part not already assigned to more specific child folders.
        public let isRemainder: Bool
        public let canExplore: Bool
    }

    public struct Bucket: Identifiable, Sendable {
        public let id: Category
        public let sources: [Source]
        public let bytes: Int64
    }

    public let buckets: [Bucket]
    public let mappedBytes: Int64
    public let isComplete: Bool
    public let disk: DiskSpace?
    /// A difference between two accounting methods, not the size of macOS or recoverable space.
    public let unmappedBytes: Int64?

    public init(snapshot: DiskUsageSnapshot) {
        let root = snapshot.root
        mappedBytes = max(0, root.bytes)
        isComplete = root.isComplete
        if let volume = snapshot.disk, volume.totalBytes > 0,
            (0...volume.totalBytes).contains(volume.availableBytes)
        {
            disk = volume
            unmappedBytes = volume.usedBytes >= mappedBytes ? volume.usedBytes - mappedBytes : nil
        } else {
            disk = nil
            unmappedBytes = nil
        }

        var sources: [Category: [Source]] = [:]
        Self.collect(root, path: "", fallback: .other, into: &sources)
        buckets = sources.map { category, entries in
            let sorted = entries.sorted { a, b in
                a.bytes == b.bytes ? a.id.path < b.id.path : a.bytes > b.bytes
            }
            return Bucket(id: category, sources: sorted, bytes: sorted.reduce(0) { $0 + $1.bytes })
        }.sorted { a, b in
            a.bytes == b.bytes ? a.id.rawValue < b.id.rawValue : a.bytes > b.bytes
        }
    }

    // Match only known locations relative to home. A folder called Caches inside Documents is still personal.
    private static let categories: [String: Category] = [
        "Desktop": .personal, "Documents": .personal, "Pictures": .personal, "Movies": .personal,
        "Music": .personal, "Downloads": .downloads, "Applications": .applications, ".Trash": .trash,
        "Library/Containers": .appData, "Library/Group Containers": .appData,
        "Library/Application Support": .appData, "Library/Preferences": .appData,
        "Library/Developer": .developer, ".npm": .developer, ".cargo": .developer, ".rustup": .developer,
        ".gradle": .developer, ".swiftpm": .developer, ".bun": .developer,
        "Library/Caches": .caches, "Library/Logs": .caches, ".cache": .caches,
        ".ollama/models": .models, ".lmstudio/models": .models, ".cache/huggingface": .models,
        ".cache/lm-studio/models": .models,
    ]

    /// Stop at category boundaries. Only a few branches have more specific assignments further down.
    private static let split: Set<String> = ["", "Library", ".cache", ".cache/lm-studio", ".ollama", ".lmstudio"]

    private static func collect(
        _ item: DiskUsageItem, path: String, fallback: Category, into sources: inout [Category: [Source]]
    ) {
        guard item.bytes > 0 else { return }
        let category = item.kind == .folder ? categories[path] ?? fallback : fallback
        var remaining = item.bytes
        if item.kind == .folder, split.contains(path), let children = item.children {
            for child in children {
                guard child.bytes > 0, child.bytes <= remaining else { continue }
                let childPath = path.isEmpty ? child.name : "\(path)/\(child.name)"
                collect(child, path: childPath, fallback: category, into: &sources)
                remaining -= child.bytes
            }
        }
        // Includes the top-50 cutoff and branches whose detail was never retained. Don't guess at their contents.
        guard remaining > 0 else { return }
        let remainder = remaining != item.bytes
        sources[category, default: []].append(
            Source(
                id: item.url, bytes: remaining, isRemainder: remainder,
                canExplore: !remainder && !path.isEmpty && item.kind == .folder && item.children != nil))
    }
}
