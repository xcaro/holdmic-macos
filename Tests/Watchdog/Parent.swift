import Foundation
import HoldMicCore

@main enum Parent {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let path = URL(fileURLWithPath: CommandLine.arguments[2])
        let mode = CommandLine.arguments[3]
        let session = UUID()
        var lock = SessionLock(folder: folder)
        guard lock != nil else { exit(1) }
        defer { withExtendedLifetime(lock) {} }
        let log = try RecoveryLog(url: folder.appendingPathComponent("recovery.json"))
        try log.update {
            $0.sessionID = session
            $0.enabled = true
            $0.blocked = mode == "blocked"
            $0.privacyEnabled = true
            $0.selectedUIDs = ["a"]
            $0.lifecycle = .active
        }
        func report(_ text: String) { print(text); fflush(stdout) }
        func start() throws -> WatchdogProcess {
            let process = try WatchdogProcess(executable: path, folder: folder, session: session)
            try process.arm()
            report("ARMED \(process.pid)")
            return process
        }
        var child: WatchdogProcess?
        do { child = try start() }
        catch { report("DEGRADED \(error)"); return }
        while let command = readLine() {
            switch command {
            case "status": report(child?.running == true ? "RUNNING" : "DEGRADED")
            case "race":
                guard child?.requestDisarm() == true else { exit(1) }
                _exit(0)
            case "disable":
                report(child?.disarm() == true ? "DISARMED" : "ERROR")
                child = nil
            case "enable": child = try start()
            case "stale":
                try log.update { $0.sessionID = UUID() }
                report("STALE")
            case "intent":
                try log.update { $0.lifecycle = .restoring }
                report("RESTORING")
            case "eof":
                child = nil
                report("EOF")
            case "unlock":
                lock = nil
                report("UNLOCKED")
            default: return
            }
        }
    }
}
