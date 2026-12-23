import Darwin
import Foundation
import os
import PulseCore

/// The `steinra` command inside this app, started for a step that has to outlive Steinra: the crash watcher and an update's swap.
public enum HelperProcess {
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "gate")
    /// A build run from the source folder has none beside it: nothing to restart it with.
    public static var own: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/steinra").path }

    /// false: it did not start.
    @discardableResult public static func start(_ arguments: [String], program: String = own) -> Bool { spawn(program, arguments, output: nil) != nil }

    /// Started, and it has said itself that it can do its part (`sayReady`). nil when it has not within these seconds: it is ended then.
    /// Steinra closes for an update only after that. A helper that never ran, or that waited for his answer to a question of macOS's, left him
    /// without a Steinra: 81 s in a rehearsal, all night with nobody at the Mac (T230).
    public static func startReady(_ arguments: [String], within seconds: Int = 10, program: String = own) -> pid_t? {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return nil }
        // No other program started meanwhile keeps an end of it open.
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        defer { close(ends[0]) }
        let started = spawn(program, arguments, output: ends[1])
        close(ends[1])
        guard let pid = started else { return nil }
        var answer = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0), word: UInt8 = 0, got: Int32
        repeat { got = poll(&answer, 1, Int32(seconds * 1000)) } while got < 0 && errno == EINTR
        // A helper that has gone without a word is an answer too: nothing is left to read then.
        if got > 0, read(ends[0], &word, 1) == 1 { return pid }
        log.error("steinra \(arguments.first ?? "", privacy: .public) did not say that it is ready")
        end(pid)
        return nil
    }

    /// Said by a helper that was started with `startReady`. Nobody listens afterwards: what it prints goes nowhere.
    public static func sayReady() {
        var word: UInt8 = 1
        _ = write(1, &word, 1)
        let nowhere = open("/dev/null", O_WRONLY)
        if nowhere >= 0 { dup2(nowhere, 1); close(nowhere) }
    }

    /// Ends one that is not needed after all. It is this program's own child, so its number is still its own.
    public static func end(_ pid: pid_t) {
        kill(pid, SIGKILL)
        var status: Int32 = 0
        for _ in 0..<50 where waitpid(pid, &status, WNOHANG) == 0 { usleep(10_000) }
    }

    private static func spawn(_ program: String, _ arguments: [String], output: Int32?) -> pid_t? {
        guard FileManager.default.isExecutableFile(atPath: program) else { return nil }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in [0, 1, 2] {
            if fd == 1, let output { posix_spawn_file_actions_adddup2(&actions, output, 1) } else {
                posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
            }
        }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own session, so it is not ended with Steinra; no other open file of Steinra's goes with it.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv = [program] + arguments
        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, program, &actions, &attributes, cArgs, environ)
        if rc != 0 { log.error("gate: steinra \(arguments.first ?? "", privacy: .public) did not start (\(rc, privacy: .public))") }
        return rc == 0 ? pid : nil
    }
}
