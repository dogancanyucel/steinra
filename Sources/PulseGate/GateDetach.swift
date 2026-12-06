import Darwin
import Foundation
import PulseCore
import PulseProbes

/// Starts `steinra run` in its own session with its output in the job's log file, and returns at once — for a caller
/// that cannot wait: MCP's run_job (a tool call cannot wait hours for a GPU) and a timed `steinra run --at` (T44: a
/// foreground wait of hours would block an agent's shell, as `at` does not).
enum GateDetach {
    /// The log a detached job writes, by its id.
    static func log(_ files: GateFiles, id: String) -> URL { files.logsDir.appendingPathComponent(id + ".log") }

    /// - argv: the whole command, `argv[0]` the steinra executable itself.
    /// Returns the log's path, or why it could not start.
    static func start(_ argv: [String], id: String, folder: String, files: GateFiles) -> Result<URL, GateDetachError> {
        let log = log(files, id: id)
        do { try FileManager.default.createDirectory(at: files.logsDir, withIntermediateDirectories: true) } catch {
            return .failure(GateDetachError(text: "could not make the log folder: \(error.localizedDescription)"))
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir_np(&actions, folder)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own session: the job outlives the caller (the agent's tool process or shell may end first).
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, argv[0], &actions, &attributes, cArgs, environ)
        guard rc == 0 else { return .failure(GateDetachError(text: "could not start: \(String(cString: strerror(rc)))")) }
        return .success(log)
    }
}
