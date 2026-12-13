import Foundation

public enum WebBrowser: String, CaseIterable, Sendable, Identifiable {
    case safari = "com.apple.Safari"
    case chrome = "com.google.Chrome"
    case firefox = "org.mozilla.firefox"
    case edge = "com.microsoft.edgemac"
    case brave = "com.brave.Browser"
    case arc = "company.thebrowser.Browser"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .safari: "Safari"
        case .chrome: "Google Chrome"
        case .firefox: "Firefox"
        case .edge: "Microsoft Edge"
        case .brave: "Brave"
        case .arc: "Arc"
        }
    }

    /// Only cache trees. Never fall back to searching Application Support for a missing cache.
    private var cacheFolder: String {
        switch self {
        case .safari: id
        case .chrome: "Google/Chrome"
        case .firefox: "Firefox/Profiles"
        case .edge: "Microsoft Edge"
        case .brave: "BraveSoftware/Brave-Browser"
        case .arc: "Arc/User Data"
        }
    }

    fileprivate var root: String {
        let library = self == .safari ? "Library/Containers/\(id)/Data/Library" : "Library"
        return "\(library)/Caches/\(cacheFolder)"
    }

    fileprivate var cacheName: String {
        switch self {
        case .safari: "WebKitCache"
        case .firefox: "cache2"
        default: "Cache"
        }
    }

    fileprivate func acceptsProfile(_ name: String) -> Bool {
        switch self {
        case .safari: false
        case .firefox: !name.hasPrefix(".")
        default: name == "Default" || name.wholeMatch(of: /Profile [0-9]+/) != nil
        }
    }

    /// System Junk offers whole children of Library/Caches, so reserve their parents too.
    static let reservedCacheNames = Set(
        allCases.flatMap { browser in
            [browser.id.lowercased(), browser.cacheFolder.prefix { $0 != "/" }.lowercased()]
        })
}

public struct BrowserCacheScanner: Sendable {
    public struct Item: Identifiable, Sendable {
        public let browser: WebBrowser
        public let profile: String?
        public let url: URL
        public let size: Int64
        public var id: URL { url }
        fileprivate let identity: DirectoryID
    }

    public struct Result: Sendable {
        public fileprivate(set) var items: [Item] = []
        public fileprivate(set) var hasUnreadableLocations = false
    }

    fileprivate struct DirectoryID: Equatable, Sendable {
        let volume: UInt64
        let file: UInt64
    }

    private let home: URL

    public init(home: URL = .homeDirectory) {
        self.home = home
    }

    /// Blocking. Safari has a single sandbox cache; other browsers have one HTTP cache per profile.
    public func scan(_ browser: WebBrowser, hasFullDiskAccess: Bool, excluding exclusions: ExclusionList) -> Result {
        var result = Result()
        let root = home.appending(path: browser.root, directoryHint: .isDirectory)
        guard !exclusions.covers(root) else { return result }
        guard browser != .safari || hasFullDiskAccess else {
            result.hasUnreadableLocations = true
            return result
        }
        do {
            guard try directoryID(root) != nil else { return result }
            let profiles: [String?]
            if browser == .safari {
                profiles = [nil]
            } else {
                profiles = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
                    .filter(browser.acceptsProfile).sorted()
            }
            for profile in profiles {
                if Task.isCancelled { break }
                let parent = profile.map { root.appending(component: $0, directoryHint: .isDirectory) } ?? root
                let url = parent.appending(component: browser.cacheName, directoryHint: .isDirectory)
                do {
                    guard let identity = try directoryID(url), !exclusions.blocks(url) else { continue }
                    let measurement = DirectorySize.measure(url)
                    guard measurement.isComplete else {
                        result.hasUnreadableLocations = true
                        continue
                    }
                    if measurement.bytes > 0, !Task.isCancelled {
                        result.items.append(
                            Item(
                                browser: browser, profile: profile, url: url, size: measurement.bytes,
                                identity: identity))
                    }
                } catch {
                    if FileRemover.reason(for: error) != .notFound { result.hasUnreadableLocations = true }
                }
            }
        } catch {
            if FileRemover.reason(for: error) != .notFound { result.hasUnreadableLocations = true }
        }
        return result
    }

    /// Recheck each selected folder, even when two profiles belong to the same browser.
    public func moveToTrash(
        _ item: Item, excluding exclusions: ExclusionList, isRunning: (WebBrowser) -> Bool,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> Bool {
        moveResult(item, excluding: exclusions, isRunning: isRunning, operation: operation) == .moved
    }

    public func moveResult(
        _ item: Item, excluding exclusions: ExclusionList, isRunning: (WebBrowser) -> Bool,
        operation: @escaping FileRemover.Operation = FileRemover.fileManagerOperation
    ) -> ReviewedMove {
        guard (try? directoryID(item.url)) == item.identity else { return .changed }
        guard !isRunning(item.browser) else { return .running }
        let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
        let root = home.appending(path: item.browser.root, directoryHint: .isDirectory)
        return ReviewedMove(remover.remove([item.url], method: .moveToTrash, allowedRoots: [root]))
    }

    /// Check every component below home without following links. A replaced profile or cache must be reviewed again.
    private func directoryID(_ url: URL) throws -> DirectoryID? {
        let parts = url.pathComponents
        guard PathGuard.isStrictlyInside(parts, home.pathComponents) else { return nil }
        var path = home.path(percentEncoded: false)
        var attributes: [FileAttributeKey: Any] = [:]
        for part in parts.dropFirst(home.pathComponents.count) {
            path += "/" + part
            attributes = try FileManager.default.attributesOfItem(atPath: path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { return nil }
        }
        guard let volume = attributes[.systemNumber] as? NSNumber, let file = attributes[.systemFileNumber] as? NSNumber
        else { return nil }
        return DirectoryID(volume: volume.uint64Value, file: file.uint64Value)
    }
}
