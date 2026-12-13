import Foundation

public struct DiskSpace: Sendable, Hashable, Codable {
    public let volumeName: String
    public let totalBytes: Int64
    /// Free space as Finder reports it, including purgeable space macOS reclaims on demand.
    public let availableBytes: Int64

    public var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    public var usedFraction: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0 }

    public init(volumeName: String, totalBytes: Int64, availableBytes: Int64) {
        self.volumeName = volumeName
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }

    /// The startup disk. Blocking, but fast.
    public static func startupDisk() throws -> DiskSpace {
        try volume(containing: URL(filePath: "/"))
    }

    /// A home folder need not be on the startup volume. Missing capacity is not a full disk.
    public static func volume(containing folder: URL) throws -> DiskSpace {
        // Don't reuse cached URL resource values from an earlier scan.
        let location = URL(filePath: folder.path(percentEncoded: false), directoryHint: .isDirectory)
        let values = try location.resourceValues(forKeys: [
            .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        guard let total = values.volumeTotalCapacity, total > 0,
            let available = values.volumeAvailableCapacityForImportantUsage
                ?? values.volumeAvailableCapacity.map(Int64.init),
            available >= 0, available <= Int64(total)
        else { throw CocoaError(.fileReadUnknown) }
        return DiskSpace(
            volumeName: values.volumeLocalizedName ?? "Macintosh HD", totalBytes: Int64(total),
            availableBytes: available)
    }
}
