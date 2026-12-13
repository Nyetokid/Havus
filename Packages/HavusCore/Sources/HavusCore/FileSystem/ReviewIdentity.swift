import Darwin
import Foundation

/// Session-only identity of the top-level item the user reviewed. Inspect the link itself, not its destination.
struct ReviewIdentity: Sendable, Hashable {
    let device: dev_t
    let inode: ino_t
    let length: Int64
    let seconds: Int
    let nanos: Int

    init?(_ url: URL, regularOnly: Bool = false) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0,
            !regularOnly || info.st_mode & S_IFMT == S_IFREG
        else { return nil }
        device = info.st_dev
        inode = info.st_ino
        length = info.st_size
        seconds = info.st_ctimespec.tv_sec
        nanos = info.st_ctimespec.tv_nsec
    }
}
