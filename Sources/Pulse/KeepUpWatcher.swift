import Darwin
import Foundation
import os
import PulseCore

/// T90-Mac: Steinra is opened again after a crash (owner 2026-12-05, DECISIONS: one behaviour with Windows). macOS has
/// no app restart of its own, so each Steinra starts `steinra keep-up` beside itself, in its own session so it outlives
/// Steinra; it sleeps in the kernel until Steinra ends and judges then (`CrashRestart`). Ruled out: a launchd agent
/// with KeepAlive, which would have to start Steinra itself — every `open`, the Dock and Open at login would race it
/// for the one copy — and adds a Login Items entry the owner must allow.
enum KeepUpWatcher {
    private static let log = Logger(subsystem: ThisApp.bundleID, category: "gate")

    static func start() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/steinra").path
        // A build run from the source folder has no helper beside it: nothing to restart it with.
        guard FileManager.default.isExecutableFile(atPath: helper) else { return }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in [0, 1, 2] { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own session, so it is not ended with Steinra; no other open file of Steinra's goes with it.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv = [helper, "keep-up", "--pid", String(getpid())]
        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, helper, &actions, &attributes, cArgs, environ)
        if rc != 0 { log.error("gate: the crash watcher did not start (\(rc, privacy: .public))") }
    }
}
