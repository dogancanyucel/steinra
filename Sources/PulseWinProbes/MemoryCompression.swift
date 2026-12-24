import PulseCore
import WinSDK

/// Whether Windows squeezes unused memory now, and turning it on through Windows' own permission prompt (T287).
public enum MemoryCompression {
    /// One walk of the process list, a few milliseconds.
    public static func read() -> WinCompression? { WinCompression.state(processes: ProcessList.read()?.map(\.name)) }

    public enum Outcome: Sendable, Equatable {
        case on
        /// Windows took it, and has not begun by itself: with its next start.
        case afterRestart
        case refused(Refusal)
    }

    /// How long Windows is given to begin once the step is done: on the laptop it had begun within 7 s.
    static let begins: DWORD = 10_000

    /// Holds its thread until he has answered Windows' prompt and Windows has begun: a worker's.
    public static func turnOn(owner: UInt) -> Outcome {
        if let refusal = BackgroundItems.runElevated(WinCompression.turnOn.tool, WinCompression.turnOn.parameters, owner: owner) { return .refused(refusal) }
        return wait(read: read, pause: { Sleep(250) }, tries: Int(begins / 250))
    }

    /// - read, pause: a test's stand-ins.
    static func wait(read: () -> WinCompression?, pause: () -> Void, tries: Int) -> Outcome {
        for _ in 0..<tries {
            if read() == .on { return .on }
            pause()
        }
        return read() == .on ? .on : .afterRestart
    }
}
