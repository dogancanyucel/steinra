import Foundation

/// What `steinra` prints. Its reader may be gone: a Terminal tab he closed, an agent that ended. `FileHandle.write(_:)` raises there, and a `steinra run`
/// that said "stopped while waiting" to a closed tab ended in a crash instead (2026-12-22, a report on the owner's Mac). Nobody is left to tell.
public enum GateOutput {
    public static func error(_ line: String) { try? FileHandle.standardError.write(contentsOf: Data((line + "\n").utf8)) }
    public static func out(_ line: Data) { try? FileHandle.standardOutput.write(contentsOf: line + Data("\n".utf8)) }
}
