import Foundation

public struct JunkItem: Sendable, Hashable, Identifiable {
    public let ruleID: JunkRule.ID
    /// What the user sees: a child folder, or the rule's whole location.
    public let url: URL
    /// What actually gets removed. For `.wholeContents` rules these are the location's children.
    public let removalTargets: [URL]
    public let size: Int64
    /// Named after an app that is running right now.
    public let isInUse: Bool
    /// Bytes on disk of each removal target.
    let targetSizes: [URL: Int64]

    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    /// Bytes on disk of `targets`, such as the removal targets a cleanup managed to remove.
    public func size(of targets: some Sequence<URL>) -> Int64 {
        targets.reduce(0) { $0 + (targetSizes[$1] ?? 0) }
    }
}

public struct JunkScanResult: Sendable, Identifiable {
    public enum Status: Sendable, Hashable {
        case ok
        case notFound
        case noPermission
        /// At least one child couldn't be fully measured and was omitted from the removable targets.
        case partial
    }

    public var isComplete: Bool { status != .noPermission && status != .partial }
    public let rule: JunkRule
    public let status: Status
    public let items: [JunkItem]

    public var id: JunkRule.ID { rule.id }
    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    /// Keep the reviewed snapshot, including any children of a grouped item that couldn't be removed.
    /// Don't pick up new files (especially new Trash contents) until the next explicit scan.
    public func removing(_ removed: Set<URL>) -> JunkScanResult {
        guard !removed.isEmpty else { return self }
        let remaining = items.compactMap { item -> JunkItem? in
            let targets = item.removalTargets.filter { !removed.contains($0) }
            guard !targets.isEmpty else { return nil }
            guard targets.count != item.removalTargets.count else { return item }
            return JunkItem(
                ruleID: item.ruleID, url: item.url, removalTargets: targets, size: item.size(of: targets),
                isInUse: item.isInUse, targetSizes: item.targetSizes.filter { !removed.contains($0.key) })
        }
        return JunkScanResult(rule: rule, status: status, items: remaining)
    }

    /// The same result without the items `exclusions` blocks, for exclusions added after the scan.
    ///
    /// An item goes away as a whole when any of its removal targets is blocked: its size covers all of them, so a
    /// new scan is what brings back the rest.
    public func excluding(_ exclusions: ExclusionList) -> JunkScanResult {
        guard !exclusions.isEmpty else { return self }
        let kept = items.filter { !$0.removalTargets.contains(where: exclusions.blocks) }
        return JunkScanResult(rule: rule, status: status, items: kept)
    }
}

public struct JunkScanner: Sendable {
    public let home: URL
    public let rules: [JunkRule]

    /// Names that are never worth listing.
    static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    public init(home: URL = .homeDirectory, rules: [JunkRule] = JunkRule.catalog) {
        self.home = home
        self.rules = rules
    }

    /// Blocking. Call from a background task.
    /// - Parameters:
    ///   - inUseNames: Bundle identifiers of running apps; matching items start unselected.
    ///   - exclusions: Entries they block are left out, and aren't measured either.
    public func scan(
        _ rule: JunkRule, inUseNames: Set<String> = [], excluding exclusions: ExclusionList = ExclusionList()
    ) -> JunkScanResult {
        let location = rule.location(in: home)
        let children: [URL]
        do {
            let claimed = claimedNames(for: rule)
            children = try FileManager.default.contentsOfDirectory(
                at: location, includingPropertiesForKeys: nil, options: []
            ).filter { child in
                let name = child.lastPathComponent
                // Browser caches require explicit selection and a fresh running-app check, even after Scan Junk.
                if rule.id == .userCaches, WebBrowser.reservedCacheNames.contains(name.lowercased()) { return false }
                return !Self.ignoredNames.contains(name) && !rule.excludedNames.contains(name)
                    && !claimed.contains(name) && !exclusions.blocks(child)
            }
        } catch {
            let missing = FileRemover.reason(for: error) == .notFound
            return JunkScanResult(rule: rule, status: missing ? .notFound : .noPermission, items: [])
        }

        var status = JunkScanResult.Status.ok
        func measuredSize(_ child: URL) -> Int64? {
            let measurement = DirectorySize.measure(child)
            guard measurement.isComplete else {
                status = .partial
                return nil
            }
            return measurement.bytes
        }

        switch rule.strategy {
        case .eachChild:
            var items: [JunkItem] = []
            for child in children {
                if Task.isCancelled { break }
                guard let size = measuredSize(child), size > 0 else { continue }
                items.append(
                    JunkItem(
                        ruleID: rule.id, url: child, removalTargets: [child], size: size,
                        isInUse: inUseNames.contains(child.lastPathComponent), targetSizes: [child: size]))
            }
            return JunkScanResult(rule: rule, status: status, items: items.sorted { $0.size > $1.size })

        case .wholeContents:
            var sizes: [URL: Int64] = [:]
            for child in children {
                if Task.isCancelled { break }
                sizes[child] = measuredSize(child)
            }
            let size = sizes.values.reduce(0, +)
            // The Trash can contain empty folders and zero-byte files. Never add an unreadable child back.
            guard size > 0 || (rule.id == .trash && !sizes.isEmpty) else {
                return JunkScanResult(rule: rule, status: status, items: [])
            }
            let item = JunkItem(
                ruleID: rule.id, url: location, removalTargets: children.filter { sizes[$0] != nil }, size: size,
                isInUse: false, targetSizes: sizes)
            return JunkScanResult(rule: rule, status: status, items: [item])
        }
    }

    /// Direct children owned by a more specific rule, e.g. `Homebrew` inside `Library/Caches`.
    /// Those are listed under their own rule so nothing is counted twice.
    func claimedNames(for rule: JunkRule) -> Set<String> {
        let parent = rule.relativePath.split(separator: "/")
        return Set(
            rules.compactMap { other in
                let components = other.relativePath.split(separator: "/")
                guard other.id != rule.id, components.count == parent.count + 1, components.starts(with: parent)
                else { return nil }
                return components.last.map(String.init)
            })
    }
}
