import EyeCore
import Foundation

/// Keeps the app to a single running instance by holding an exclusive lock on a file.
///
/// A file lock works for the bare binary and the bundled app alike, and the kernel releases it
/// if the process dies, so there is never a stale lock to clean up.
final class InstanceLock {
    private let descriptor: Int32

    /// Takes the lock at `url`. Returns `nil` if another process already holds it.
    init?(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let fd = open(url.path(percentEncoded: false), O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(fd)
            if error == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }

        descriptor = fd
    }

    deinit {
        // Closing the descriptor releases the lock.
        close(descriptor)
    }

    static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: AppIdentity.name, directoryHint: .isDirectory)
            .appending(path: "instance.lock", directoryHint: .notDirectory)
    }
}
