import Foundation

/// A short-lived index for one successful operation. No paths go to defaults, logs or Cleanup History.
struct RemovedPaths {
    private var paths = Set<String>()
    private var parents = Set<String>()

    init(_ urls: some Sequence<URL>) {
        for url in urls {
            var path = Self.key(url)
            paths.insert(path)
            while let slash = path.lastIndex(of: "/"), slash != path.startIndex {
                path.removeSubrange(slash...)
                if !parents.insert(path).inserted { break }
            }
        }
    }

    var isEmpty: Bool { paths.isEmpty }

    func covers(_ url: URL) -> Bool {
        var path = Self.key(url)
        while !paths.contains(path) {
            guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return false }
            path.removeSubrange(slash...)
        }
        return true
    }

    func overlaps(_ url: URL) -> Bool { covers(url) || parents.contains(Self.key(url)) }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }
}

@MainActor
protocol ReviewOwner: AnyObject {
    var reviewLink: ReviewLink { get }
    func invalidate(_ paths: RemovedPaths)
}

/// Models live for the window's lifetime. Reapply changes that arrived while a background scan was preparing
/// a replacement list; otherwise an old scan could resurrect files removed from the previous list.
@MainActor
final class ReviewLink {
    private weak var owner: (any ReviewOwner)?
    private var sinks: [(RemovedPaths) -> Void] = []
    private var pending: [RemovedPaths]?

    static func connect(_ pages: [any ReviewOwner]) {
        for page in pages {
            let link = page.reviewLink
            link.owner = page
            link.sinks = pages.filter { $0 !== page }.map { peer in
                { [weak peer] paths in peer?.reviewLink.receive(paths) }
            }
        }
    }

    func publish(_ urls: some Sequence<URL>) {
        let paths = RemovedPaths(urls)
        guard !paths.isEmpty else { return }
        for sink in sinks { sink(paths) }
    }

    private func receive(_ paths: RemovedPaths) {
        pending?.append(paths)
        owner?.invalidate(paths)
    }

    func beginScan() { pending = [] }
    func cancelScan() { pending = nil }

    func finishScan() {
        let updates = pending ?? []
        pending = nil
        for paths in updates { owner?.invalidate(paths) }
    }
}
