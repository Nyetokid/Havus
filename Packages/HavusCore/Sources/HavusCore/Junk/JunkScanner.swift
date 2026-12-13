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
    struct Target: Sendable, Hashable {
        let bytes: Int64
        let identity: ReviewIdentity
    }
    let targets: [URL: Target]

    public func matchesReview(_ url: URL) -> Bool {
        guard let expected = targets[url] else { return false }
        return ReviewIdentity(url) == expected.identity
    }

    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    /// Bytes on disk of `targets`, such as the removal targets a cleanup managed to remove.
    public func size(of targets: some Sequence<URL>) -> Int64 {
        targets.reduce(0) { $0 + (self.targets[$1]?.bytes ?? 0) }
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
                isInUse: item.isInUse, targets: item.targets.filter { !removed.contains($0.key) })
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
        func measure(_ child: URL) -> JunkItem.Target? {
            let measurement = DirectorySize.measure(child)
            guard measurement.isComplete, let identity = ReviewIdentity(child) else {
                status = .partial
                return nil
            }
            return JunkItem.Target(bytes: measurement.bytes, identity: identity)
        }

        switch rule.strategy {
        case .eachChild:
            var items: [JunkItem] = []
            for child in children {
                if Task.isCancelled { break }
                guard let target = measure(child), target.bytes > 0 else { continue }
                items.append(
                    JunkItem(
                        ruleID: rule.id, url: child, removalTargets: [child], size: target.bytes,
                        isInUse: inUseNames.contains(child.lastPathComponent), targets: [child: target]))
            }
            return JunkScanResult(rule: rule, status: status, items: items.sorted { $0.size > $1.size })

        case .wholeContents:
            var targets: [URL: JunkItem.Target] = [:]
            for child in children {
                if Task.isCancelled { break }
                targets[child] = measure(child)
            }
            let size = targets.values.reduce(0) { $0 + $1.bytes }
            // The Trash can contain empty folders and zero-byte files. Never add an unreadable child back.
            guard size > 0 || (rule.id == .trash && !targets.isEmpty) else {
                return JunkScanResult(rule: rule, status: status, items: [])
            }
            let item = JunkItem(
                ruleID: rule.id, url: location, removalTargets: children.filter { targets[$0] != nil }, size: size,
                isInUse: false, targets: targets)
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
