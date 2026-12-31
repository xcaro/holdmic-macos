import Foundation

public final class SessionLock {
    private let descriptor: Int32
    public init?(folder: URL) {
        let path = folder.appendingPathComponent("session.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        descriptor = fd
    }
    deinit { close(descriptor) }
}
