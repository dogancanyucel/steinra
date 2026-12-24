/// Windows' memory compression (T287, owner 2026-12-24: Steinra notices by itself that it is off, and says so once). Windows squeezes what programs hold and do not use, and
/// keeps it in memory, in a process of its own; while its SysMain service is off that process never comes. On the laptop whatever had set Windows up had turned the service off:
/// beside one running Unreal test 0.5 GB were free, and 2.5 GB two minutes after it was on, without a restart. macOS always does it.
public enum WinCompression: Sendable, Equatable {
    case on, off

    /// By the names of the running processes: Windows calls the one that holds the squeezed memory so in every language. nil when the list was not read whole, which its first
    /// program, always there, shows: an unread list is no sign that anything is off.
    public static func state(processes names: [String]?) -> Self? {
        guard let names, names.contains("System") else { return nil }  // not words: Windows' own name
        return names.contains("Memory Compression") ? .on : .off  // not words: Windows' own name
    }

    /// What he was told or has chosen, kept from start to start.
    public enum Word: String, Sendable {
        /// The notice came once.
        case told
        /// He keeps it off: no card, no notice, and nothing for him to look after on Health check.
        case kept
    }

    /// Once he has turned it on himself, keeping it off is no longer his wish: turned off again by something else, it needs looking after like any.
    public static func word(_ word: Word?, turnedOn: Bool) -> Word? { turnedOn && word == .kept ? .told : word }

    /// Free up memory offers to turn it on. - asked: he came from Health check's row, which is the way back for him who once kept it off.
    public static func isOffered(_ state: Self?, word: Word?, asked: Bool = false) -> Bool { state == .off && (word != .kept || asked) }

    /// The notice, once in all.
    public static func isToBeTold(_ state: Self?, word: Word?) -> Bool { state == .off && word == nil }

    /// Health check's row.
    public static func status(_ state: Self?, word: Word?) -> HealthCheck.Status {
        switch state {
        case .on: .good
        case .off: word == .kept ? .info : .attention
        case nil: .unknown
        }
    }

    /// What Windows' own PowerShell runs once he has answered its permission prompt: the service starts with Windows from then on and runs now, and the setting itself is on. A fixed
    /// text, read from nowhere; its commands come from Windows' folder alone, or one of the same name in his documents would run with an administrator's rights.
    public static let turnOn = (tool: #"WindowsPowerShell\v1.0\powershell.exe"#,  // not words: a program and what it is given
        parameters: #"-NoProfile -NonInteractive -Command "$ErrorActionPreference = 'Stop'; $env:PSModulePath = $PSHOME + '\Modules'; Set-Service SysMain -StartupType Automatic; Start-Service SysMain; Enable-MMAgent -MemoryCompression""#)
}
