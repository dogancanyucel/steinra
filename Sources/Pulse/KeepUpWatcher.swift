import Darwin
import PulseProbes

/// T90-Mac: Steinra is opened again after a crash (owner 2026-12-05, DECISIONS: one behaviour with Windows). macOS has
/// no app restart of its own, so each Steinra starts `steinra keep-up` beside itself, in its own session so it outlives
/// Steinra; it sleeps in the kernel until Steinra ends and judges then (`CrashRestart`). Ruled out: a launchd agent
/// with KeepAlive, which would have to start Steinra itself — every `open`, the Dock and Open at login would race it
/// for the one copy — and adds a Login Items entry the owner must allow.
enum KeepUpWatcher {
    static func start() { HelperProcess.start(["keep-up", "--pid", String(getpid())]) }
}
