import PulseCore

/// What the game frame on Windows says after a quit (T115).
public enum WinGamerWords {
    /// The ones asked or ended, with their size, then each that still runs; nil when nothing was asked. An end Windows refused said nothing at
    /// all, after two questions, and one of two processes ended was told as the whole program (T223).
    public static func news(_ answers: [(program: WinProgram, answer: WinGamerPick.Answer)]) -> String? {
        let went = answers.filter { $0.answer != .open }.map(\.program)
        let asked = went.isEmpty ? nil
            : tf(.panelAskedToQuit, ["count": numberText(went.count), "size": Format.bytes(went.reduce(0) { $0 + $1.bytes })])
        let lines = [asked].compactMap { $0 } + answers.filter { $0.answer == .open }.map { tf(.quitStillOpen, ["app": $0.program.label]) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
