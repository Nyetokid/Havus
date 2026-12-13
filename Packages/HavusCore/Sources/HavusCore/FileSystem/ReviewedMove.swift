import Foundation

/// Keep diagnostic categories for this review only. Never expose raw file-system errors or persist paths.
public enum ReviewedMove: Sendable, Equatable {
    case moved, changed, attached, unknown, blocked, permission, failed, needsReview, running

    public var canRetry: Bool { self == .permission || self == .failed }

    public init(_ report: FileRemover.Report) {
        if !report.removed.isEmpty {
            self = .moved
            return
        }
        switch report.failures.first?.reason {
        case .blocked, nil: self = .blocked
        case .notFound: self = .changed
        case .permissionDenied: self = .permission
        case .other: self = .failed
        }
    }
}

public enum ScanUpdate: Sendable, Equatable {
    case discovering(Int)
    case comparing(checked: Int, total: Int)
    case measuring(Int)
}
