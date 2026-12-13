import Foundation

/// One ordered snapshot for the list and Quick Look. Build the index once per search, not on each key press.
public struct LargeFileResults: Sendable {
    public let files: [LargeFile]
    public let urls: [URL]
    public let totalSize: Int64
    private let positions: [URL: Int]

    public init(_ found: [LargeFile] = []) {
        var files: [LargeFile] = []
        var urls: [URL] = []
        var positions: [URL: Int] = [:]
        var bytes: Int64 = 0
        files.reserveCapacity(found.count)
        urls.reserveCapacity(found.count)
        positions.reserveCapacity(found.count)
        // More than one Spotlight result can resolve to the same file URL. Give it one row and one size.
        for file in found where positions[file.id] == nil {
            positions[file.id] = files.count
            files.append(file)
            urls.append(file.url)
            bytes += file.size
        }
        self.files = files
        self.urls = urls
        self.positions = positions
        totalSize = bytes
    }

    public func index(of url: URL) -> Int? { positions[url] }

    public subscript(url: URL) -> LargeFile? {
        positions[url].map { files[$0] }
    }
}
