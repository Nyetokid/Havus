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

    private var browserFolder: String {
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
        return "\(library)/Caches/\(browserFolder)"
    }

    fileprivate var profileRoot: String {
        self == .safari
            ? "Library/Containers/\(id)/Data/Library/WebKit/WebsiteDataStore"
            : "Library/Application Support/\(browserFolder)"
    }

    fileprivate var profileKinds: [BrowserCacheScanner.Kind] {
        switch self {
        case .safari: [.cache]
        case .firefox: [.formHistory, .cookies]
        default: [.history, .cookies, .siteData]
        }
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
        case .safari: UUID(uuidString: name) != nil
        case .firefox: !name.hasPrefix(".")
        default: name == "Default" || name.wholeMatch(of: /Profile [0-9]+/) != nil
        }
    }

    /// System Junk offers whole children of Library/Caches, so reserve their parents too.
    static let reservedCacheNames = Set(
        allCases.flatMap { browser in
            [browser.id.lowercased(), browser.browserFolder.prefix { $0 != "/" }.lowercased()]
        })
}

public struct BrowserCacheScanner: Sendable {
    public enum Kind: Sendable { case cache, history, formHistory, cookies, siteData }

    public struct Item: Identifiable, Sendable {
        public let browser: WebBrowser
        public let profile: String?
        public let kind: Kind
        public var url: URL { snapshot.url }
        public var size: Int64 { snapshot.size }
        public var id: URL { url }
        fileprivate let snapshot: BrowserProfileData.Snapshot
    }

    public struct Result: Sendable {
        public fileprivate(set) var items: [Item] = []
        public fileprivate(set) var hasUnreadableLocations = false
        public fileprivate(set) var hasSkippedData = false
    }

    private let home: URL

    public init(home: URL = .homeDirectory) {
        self.home = home
    }

    /// Blocking. Cache and profile roots are independent; a missing cache says nothing about profile data.
    public func scan(_ browser: WebBrowser, hasFullDiskAccess: Bool, excluding exclusions: ExclusionList) -> Result {
        var result = Result()
        let cache = home.appending(path: browser.root, directoryHint: .isDirectory)
        let profiles = home.appending(path: browser.profileRoot, directoryHint: .isDirectory)
        if browser == .safari && !hasFullDiskAccess {
            result.hasUnreadableLocations = !exclusions.covers(cache) || !exclusions.covers(profiles)
            return result
        }
        if !exclusions.covers(cache) {
            scanCaches(browser, root: cache, excluding: exclusions, into: &result)
        }
        if !Task.isCancelled, !exclusions.covers(profiles) {
            scanProfiles(browser, root: profiles, excluding: exclusions, into: &result)
        }
        return result
    }

    private func scanCaches(
        _ browser: WebBrowser, root: URL, excluding exclusions: ExclusionList, into result: inout Result
    ) {
        do {
            guard try isDirectory(root) else { return }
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
                    guard try isDirectory(url), !exclusions.blocks(url), let identity = ReviewIdentity(url) else {
                        continue
                    }
                    let measurement = DirectorySize.measure(url)
                    guard measurement.isComplete else {
                        result.hasUnreadableLocations = true
                        continue
                    }
                    if measurement.bytes > 0, !Task.isCancelled {
                        result.items.append(
                            Item(
                                browser: browser, profile: profile, kind: .cache,
                                snapshot: .init(url: url, size: measurement.bytes, identity: identity)))
                    }
                } catch {
                    if FileRemover.reason(for: error) != .notFound { result.hasUnreadableLocations = true }
                }
            }
        } catch {
            if FileRemover.reason(for: error) != .notFound { result.hasUnreadableLocations = true }
        }
    }

    private func scanProfiles(
        _ browser: WebBrowser, root: URL, excluding exclusions: ExclusionList, into result: inout Result
    ) {
        do {
            guard try isDirectory(root) else { return }
            let kinds = browser.profileKinds
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter(browser.acceptsProfile)
            for name in names.sorted() {
                let profile = root.appending(component: name, directoryHint: .isDirectory)
                guard !exclusions.covers(profile) else { continue }
                do {
                    guard try isDirectory(profile) else { continue }
                    for kind in kinds {
                        if Task.isCancelled { return }
                        do {
                            if let snapshot = try BrowserProfileData.inspect(
                                kind, in: profile, browser: browser, excluding: exclusions)
                            {
                                result.items.append(
                                    Item(browser: browser, profile: name, kind: kind, snapshot: snapshot))
                            }
                        } catch BrowserProfileData.Skip.unsafe {
                            result.hasSkippedData = true
                        } catch {
                            result.hasUnreadableLocations = true
                        }
                    }
                } catch {
                    result.hasUnreadableLocations = true
                }
            }
        } catch {
            if FileRemover.reason(for: error) != .notFound { result.hasUnreadableLocations = true }
        }
    }

    /// Recheck each selected target, even when two profiles belong to the same browser.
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
        guard !exclusions.blocks(item.url), !Task.isCancelled else { return .blocked }
        let root: URL
        // Named Safari caches live alongside site data. Recheck the entire reviewed tree below.
        if item.kind == .cache && (item.browser != .safari || item.profile == nil) {
            root = home.appending(path: item.browser.root, directoryHint: .isDirectory)
            guard (try? isDirectory(item.url)) == true, let current = ReviewIdentity(item.url),
                current.device == item.snapshot.identity.device, current.inode == item.snapshot.identity.inode
            else { return .changed }
        } else {
            guard let name = item.profile, item.browser.acceptsProfile(name) else { return .blocked }
            root = home.appending(path: item.browser.profileRoot, directoryHint: .isDirectory).appending(
                component: name, directoryHint: .isDirectory)
            guard (try? isDirectory(root)) == true,
                (try? BrowserProfileData.inspect(item.kind, in: root, browser: item.browser, excluding: exclusions))
                    == item.snapshot
            else { return .changed }
        }
        guard !isRunning(item.browser) else { return .running }
        let remover = FileRemover(pathGuard: PathGuard(home: home, exclusions: exclusions), operation: operation)
        return ReviewedMove(remover.remove([item.url], method: .moveToTrash, allowedRoots: [root]))
    }

    /// Check every component below home without following links. A replaced profile or cache must be reviewed again.
    private func isDirectory(_ url: URL) throws -> Bool {
        let parts = url.pathComponents
        guard PathGuard.isStrictlyInside(parts, home.pathComponents) else { return false }
        var path = home.path(percentEncoded: false)
        for part in parts.dropFirst(home.pathComponents.count) {
            path += "/" + part
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { return false }
        }
        return true
    }
}
