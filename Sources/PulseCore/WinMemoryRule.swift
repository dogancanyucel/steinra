/// Windows' memory warning (T51), here so the rule (PulseWinProbes' `WinWarnings`) and the sentences that name its line
/// (PulseText) read one number. Windows has no pressure level: memory is "critical" while available memory (free +
/// standby cache) is under 7 % of RAM. Measured on the 16 GB laptop (PLAN.md "T51 memory rule on Windows"): Windows
/// empties its cache first and writes nothing to the page file down to ~8 %; below 7 % it pages out, then thrashes
/// (60-100k pages read back a second). Hard faults alone are no sign: a file read held 7,000 a second for 100 s with
/// 6 GB available.
public enum WinMemoryRule {
    public static let availableFloor = 0.07
}
