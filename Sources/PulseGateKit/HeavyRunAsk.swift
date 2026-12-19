import Foundation
import PulseCore

/// T131 (Noodlewhy, 2026-12-14): `steinra run --ram 18 -- heavy-run.sh run --name nw-p2-export ...` was started by
/// Steinra at its 18 GB line, then heavy-run, which waits for what its ledger learnt (27.3 GB, clipped to 19.2), held
/// it 20 min and gave up. Cairn met the same on 2026-12-06 with `--ram 8`; the skill's rule (pass `heavy-run.sh need`
/// as --ram) did not hold. So `steinra run` asks heavy-run itself: two gates in a row decide on one figure.
public enum HeavyRunAsk {
    /// The `heavy-run.sh need` call that prints what a wrapped `heavy-run.sh run` will wait for: the script to start
    /// and its arguments; nil when the command is not such a run, or its script is not named by a path.
    /// Three shapes reach `steinra run`: the script itself, a shell given the script (`bash heavy-run.sh run ...`), and
    /// MCP's run_job, which hands its command line to `zsh -lc` as one string (`GateMCP`'s shell).
    public static func needCall(_ command: [String], folder: String, home: String = NSHomeDirectory()) -> (tool: String, args: [String])? {
        guard let words = runWords(command) else { return nil }
        // A bare name would need PATH's lookup, which the job itself does in its own shell: not guessed here.
        guard words[0].contains("/") else { return nil }
        let asked = ownFlags(words).filter { ["--name", "--need", "--need-default"].contains($0.flag) }
        guard asked.contains(where: { $0.flag == "--name" }) else { return nil }
        let script = words[0].hasPrefix("~/") ? home + words[0].dropFirst() : words[0]
        return (absolute(script, folder: folder), ["need"] + asked.flatMap { [$0.flag, $0.value] })
    }

    /// The `--name` a wrapped `heavy-run.sh run` was given, in any shape `needCall` reads (a bare script name too: no
    /// lookup is needed to read a name); nil when there is none. T143 (2026-12-18): `steinra run --ram 6 -- heavy-run.sh
    /// run --name nw-a3_lumi-export ...` was listed in My jobs as "heavy-run.sh" while heavy-run's own row named it.
    public static func runName(_ command: [String]) -> String? {
        guard let words = runWords(command) else { return nil }
        return ownFlags(words).first { $0.flag == "--name" }?.value
    }

    /// The command's words from heavy-run.sh on, when it is `heavy-run.sh run`: given directly, to a shell
    /// (`bash heavy-run.sh run ...`) or as MCP's one `zsh -lc` line.
    static func runWords(_ command: [String]) -> [String]? {
        var words = command
        if let first = words.first, shells.contains(name(first)) {
            if words.count == 3, ["-c", "-lc"].contains(words[1]) {
                // A plain line: heavy-run's own flags are single words; a quoted part only lies after `--`.
                words = words[2].split(whereSeparator: \.isWhitespace).map(String.init)
            } else {
                words.removeFirst()
            }
        }
        guard words.count > 1, name(words[0]) == "heavy-run.sh", words[1] == "run" else { return nil }
        return words
    }

    /// heavy-run's own valued flags, before `--` (after it they are the job's: Blender has a `--name` too).
    static func ownFlags(_ words: [String]) -> [(flag: String, value: String)] {
        var out: [(flag: String, value: String)] = []
        var i = 2
        while i + 1 < words.count, words[i] != "--" {
            if ["--name", "--need", "--need-default"].contains(words[i]) {
                out.append((words[i], words[i + 1]))
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    /// The GB `heavy-run.sh need` printed: its last line, a plain number; nil for anything else (no measurement yet,
    /// a refusal, an error).
    public static func printedGB(_ stdout: String) -> Double? {
        guard let line = stdout.split(whereSeparator: \.isNewline).last, let gb = Double(line.trimmingCharacters(in: .whitespaces)),
              gb.isFinite, gb > 0 else { return nil }
        return gb
    }

    /// The ask to queue with: the larger of the agent's `--ram` and heavy-run's own, but never so large that
    /// `Gate.ramProblem` would refuse it — the line a job waits for is capped at `Gate.maxShareWaitedFor` of the Mac
    /// anyway, so a learnt figure above the Mac still starts where heavy-run's own clipped wait does.
    public static func raised(ram: Double?, heavyRun: Double?, physical: UInt64) -> Double? {
        guard let heavyRun else { return ram }
        let most = (Double(physical) - Double(Gate.margin)) / Double(1 << 30)
        let wanted = max(ram ?? 0, heavyRun)
        guard most > 0 else { return ram }
        return min(wanted, (most * 10).rounded(.down) / 10)
    }

    static let shells: Set<String> = ["bash", "sh", "zsh"]

    static func name(_ path: String) -> String { String(path.split(separator: "/").last ?? Substring(path)) }

    static func absolute(_ path: String, folder: String) -> String {
        path.hasPrefix("/") ? path : URL(fileURLWithPath: folder).appendingPathComponent(path).standardizedFileURL.path
    }
}
