import Foundation

/// Helper processes the bar starts (the now playing adapter). They don't
/// die with the app on their own, so the app stops them when it quits or
/// is killed, and a new launch clears any a crash left behind.
public final class ChildProcesses: @unchecked Sendable {
    public static let shared = ChildProcesses()
    private let lock = NSLock()
    private var pids: Set<pid_t> = []
    private var signalSources: [DispatchSourceSignal] = []

    func add(_ pid: pid_t) { lock.withLock { _ = pids.insert(pid) } }
    func remove(_ pid: pid_t) { lock.withLock { _ = pids.remove(pid) } }

    /// Sends SIGTERM to every helper still running.
    public func terminateAll() {
        let all = lock.withLock { () -> Set<pid_t> in
            defer { pids = [] }
            return pids
        }
        for pid in all { kill(pid, SIGTERM) }
    }

    /// Stops the helpers on SIGTERM or SIGINT too (`pkill`, `make run`),
    /// which skip the normal quit path, then exits.
    public func handleTerminationSignals() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            s.setEventHandler { [weak self] in
                self?.terminateAll()
                exit(0)
            }
            s.resume()
            signalSources.append(s)
        }
    }

    /// Ends helpers orphaned by an earlier run that crashed: processes
    /// whose parent is launchd and whose command line contains `marker`.
    static func reapOrphans(matching marker: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-P", "1", "-f", marker]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let me = getpid()
        for pid in text.split(whereSeparator: \.isNewline).compactMap({ pid_t($0) }) where pid != me {
            kill(pid, SIGTERM)
        }
    }
}
