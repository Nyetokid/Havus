import Foundation

/// Size changes at one level of two disk maps. Never rescan a folder to fill in historical detail.
public struct DiskUsageComparison: Sendable {
    public struct Change: Identifiable, Sendable {
        public let before: DiskUsageItem?
        public let after: DiskUsageItem?
        public let id: String
        public var delta: Int64 { (after?.bytes ?? 0) - (before?.bytes ?? 0) }
    }

    /// Only a fully measured folder has a meaningful net change. Never sum the visible rows for this.
    public let delta: Int64?
    public let changes: [Change]
    /// Folders can have useful detail even when their total stayed flat or a sibling was unreadable.
    public let otherFolders: [DiskUsageItem]
    public let isPartial: Bool

    public init?(from previous: DiskUsageSnapshot, to current: DiskUsageSnapshot, path: [URL]) {
        guard previous.date < current.date, previous.hadFullDiskAccess == current.hadFullDiskAccess,
            let before = Self.folder(in: previous.root, path: path),
            let after = Self.folder(in: current.root, path: path)
        else { return nil }

        delta = before.isComplete && after.isComplete ? after.bytes - before.bytes : nil
        let fullBefore = Self.hasFullListing(before)
        let fullAfter = Self.hasFullListing(after)
        var partial = !fullBefore || !fullAfter
        let old = Dictionary(grouping: before.children ?? [], by: \.name)
        let new = Dictionary(grouping: after.children ?? [], by: \.name)
        var rows: [Change] = []
        var folders: [DiskUsageItem] = []
        for name in Set(old.keys).union(new.keys) {
            let first = old[name]?.first
            let last = new[name]?.first
            guard (old[name]?.count ?? 0) <= 1, (new[name]?.count ?? 0) <= 1 else {
                partial = true
                continue
            }
            if let first, let last, first.kind == .folder, last.kind == .folder,
                first.children != nil, last.children != nil,
                first.bytes == last.bytes || !first.isComplete || !last.isComplete
            {
                folders.append(last)
            }
            // Absence proves nothing if the other map only kept its largest children. Conversely, a
            // matching complete child is comparable even if macOS denied access to a sibling.
            guard first?.isComplete ?? fullBefore, last?.isComplete ?? fullAfter,
                first == nil || last == nil || first?.kind == last?.kind
            else {
                partial = true
                continue
            }
            let change = Change(before: first, after: last, id: name)
            if change.delta != 0 { rows.append(change) }
        }
        changes = rows.sorted { lhs, rhs in
            if lhs.delta.magnitude != rhs.delta.magnitude { return lhs.delta.magnitude > rhs.delta.magnitude }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }
        otherFolders = folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        isPartial = partial
    }

    private static func hasFullListing(_ folder: DiskUsageItem) -> Bool {
        folder.isComplete && folder.children != nil && folder.otherItems.count == 0
    }

    private static func folder(in root: DiskUsageItem, path: [URL]) -> DiskUsageItem? {
        guard root.kind == .folder, root.id == path.first else { return nil }
        var folder = root
        for id in path.dropFirst() {
            guard let next = folder.children?.first(where: { $0.id == id && $0.kind == .folder }) else { return nil }
            folder = next
        }
        return folder
    }
}
