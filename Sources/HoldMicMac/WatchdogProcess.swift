import Foundation
import Darwin

/// One child per armed session. The child's file actions are an allowlist:
/// pipe ends on stdin and stdout, no inherited audio or lock descriptors.
final class WatchdogProcess {
    enum ProcessError: Error { case pipe, spawn, handshake }
    let pid: pid_t
    private let command: Int32
    private let reply: Int32
    private let session: UUID
    private var reaped = false

    init(executable: URL, folder: URL, session: UUID) throws {
        self.session = session
        var requests: [Int32] = [-1, -1]
        var responses: [Int32] = [-1, -1]
        var spawned = false
        defer {
            if requests[0] >= 0 { close(requests[0]) }
            if responses[1] >= 0 { close(responses[1]) }
            if !spawned {
                if requests[1] >= 0 { close(requests[1]) }
                if responses[0] >= 0 { close(responses[0]) }
            }
        }
        guard pipe(&requests) == 0, pipe(&responses) == 0 else { throw ProcessError.pipe }
        for fd in requests + responses {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw ProcessError.pipe }
        }
        guard fcntl(requests[1], F_SETNOSIGPIPE, 1) == 0 else { throw ProcessError.pipe }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ProcessError.spawn }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw ProcessError.spawn }
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP)
        guard posix_spawnattr_setflags(&attributes, flags) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, requests[0], STDIN_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, responses[1], STDOUT_FILENO) == 0 else {
            throw ProcessError.spawn
        }
        var args = [strdup(executable.path), strdup(folder.path), nil]
        defer { args.forEach { free($0) } }
        var child: pid_t = 0
        guard posix_spawn(&child, executable.path, &actions, &attributes, &args, environ) == 0 else {
            throw ProcessError.spawn
        }
        spawned = true
        pid = child
        command = requests[1]
        reply = responses[0]
    }

    func arm() throws {
        guard receive("READY"), send("ARM"), receive("ARMED(\(session))") else { throw ProcessError.handshake }
    }

    func requestDisarm() -> Bool { send("DISARM") }

    func disarm() -> Bool {
        requestDisarm() && receive("DISARMED(\(session))")
    }

    var running: Bool {
        guard !reaped else { return false }
        let result = waitpid(pid, nil, WNOHANG)
        if result == pid || (result < 0 && errno == ECHILD) { reaped = true }
        return !reaped
    }

    private func send(_ verb: String) -> Bool {
        let message = "\(verb)(\(session))\n"
        return message.withCString { Darwin.write(command, $0, message.utf8.count) == message.utf8.count }
    }

    private func receive(_ expected: String) -> Bool {
        let until = ProcessInfo.processInfo.systemUptime + 1
        var descriptor = pollfd(fd: reply, events: Int16(POLLIN), revents: 0)
        var byte: UInt8 = 0
        for value in (expected + "\n").utf8 {
            while true {
                let ms = Int32(ceil((until - ProcessInfo.processInfo.systemUptime) * 1000))
                guard ms > 0 else { return false }
                let result = poll(&descriptor, 1, ms)
                if result < 0 && errno == EINTR { continue }
                guard result > 0, Darwin.read(reply, &byte, 1) == 1, byte == value else { return false }
                break
            }
        }
        return true
    }

    deinit {
        close(command)
        close(reply)
        if !reaped {
            let child = pid
            DispatchQueue.global().async {
                while waitpid(child, nil, 0) < 0 && errno == EINTR {}
            }
        }
    }
}
